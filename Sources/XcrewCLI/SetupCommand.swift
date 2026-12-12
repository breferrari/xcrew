import Foundation

import XcrewCore

/// Writes `.mobilebuildmcp/config.yaml`. Each option falls back to what the config there holds for the same container,
/// then to mcs's `MCS_RESOLVED_<KEY>`, so mcs's configure step, run on every sync, is `xcrew setup` with no arguments and
/// changes no choice the person made. An empty option names none; for `--test-scheme`, setup then picks one.
struct SetupCommand: Command {
    /// Option name → the mcs prompt key that answers it.
    public static let mcsKeys: [String: String] = [
        "container": "PROJECT",
        "test-simulator": "TEST_SIMULATOR",
        "app-simulator": "APP_SIMULATOR",
        "app-scheme": "APP_SCHEME",
        "bundle-id": "APP_BUNDLE_ID",
        "ui-scheme": "UI_TEST_SCHEME",
        "test-scheme": "TEST_SCHEME",
    ]

    let name = "setup"
    var valuedOptions: Set<String> { Set(Self.mcsKeys.keys).union(["debugger-backend", "finished-test-bundles"]) }
    let flags: Set<String> = ["force", "worktree", "no-simulator", "fresh-simulator", "auto", "choices"]
    let usage = [
        "setup [--container NAME] [--test-simulator NAME] [--app-simulator NAME]",
        "      [--app-scheme NAME] [--bundle-id ID] [--ui-scheme NAME] [--test-scheme NAME]",
        "      [--debugger-backend dap|lldb-cli] [--finished-test-bundles keep|drop] [--force]",
        "      write .mobilebuildmcp/config.yaml; simulators default to the newest iPhone installed,",
        "      and the test scheme to the shared scheme that runs the most unit-test targets; over a config for the same",
        "      container, each profile keeps what it holds unless an option names another, or none when empty",
        "setup --choices [--container NAME]   what the setup form offers, as JSON: containers, shared schemes with what each builds and tests, installed simulators, the starting picks, and the config there is; writes nothing",
        "setup --worktree [--force] [--no-simulator | --fresh-simulator] [--finished-test-bundles keep|drop]   in a linked git worktree, write its config from the main checkout's, with simulators of its own, cloned from the main checkout's while they're shut down unless --fresh-simulator; --no-simulator shares the main checkout's",
        "setup --worktree --auto [--no-simulator]   the same, silently, only where the main checkout's config is xcrew's and unedited and this worktree has none, or has the launcher's unedited copy: what the server's launcher (with --no-simulator) and a session's start run; the launcher's copy then gets simulators of its own",
    ]

    /// The flags setup's automatic worktree form takes besides `--worktree` and `--auto`.
    static let autoTakes: Set = ["no-simulator"]

    /// The container the config at the project builds, which setup keeps unless an option names another.
    static func chosenContainer(_ yaml: String?, in context: CheckContext) -> String? {
        yaml.flatMap { SetupChoices.Picks.container(in: $0, root: context.project.root, home: context.machine.home) }
    }

    /// The container setup builds when no option or config names one: mcs's answer, else the default below.
    static func container(in context: CheckContext) throws -> String {
        try mcsKeys["container"].flatMap { context.machine.value("MCS_RESOLVED_\($0)") } ?? defaultContainer(in: context.project)
    }

    /// The container to build when none is named: the nearest, and in a generated project the one beside its manifests,
    /// since a module's own project isn't the app. Below the root, two folders' containers equally near are a question.
    static func defaultContainer(in project: Project) throws -> String {
        let layout = project.layout(.anywhereButHome)
        let containers = layout.containers
        let manifests = layout.generator
        let candidates = manifests.map { manifests in containers.filter { ($0 as NSString).deletingLastPathComponent == manifests.path } } ?? containers
        guard let nearest = candidates.first else {
            if let manifests, !containers.isEmpty {
                throw UsageError(description: "no workspace beside the manifests in \(manifests.path.isEmpty ? "the project root" : manifests.path) yet: generate it first, or pass --container")
            }
            throw UsageError(description: "no .xcworkspace or .xcodeproj in \(project.root.path) or a folder or two below it: generate it first, or pass --container")
        }
        // A workspace and the project beside it are one choice; containers come workspaces first.
        let folders = candidates.reduce(into: [String: String]()) { $0[($1 as NSString).deletingLastPathComponent] = $0[($1 as NSString).deletingLastPathComponent] ?? $1 }
        if folders.count > 1, nearest.contains("/") {
            throw UsageError(description: "several projects a folder or two down (\(folders.values.sorted().joined(separator: ", "))): pass --container")
        }
        return nearest
    }

    func run(_ invocation: Invocation) async throws -> Int32 {
        let context = invocation.context
        if invocation.arguments.has("auto"), !invocation.arguments.has("worktree") {
            throw UsageError(description: "setup --auto goes with --worktree")
        }
        if invocation.arguments.has("choices") { return try await choices(invocation) }
        if invocation.arguments.has("worktree") { return try await worktree(invocation) }
        for flag in ["no-simulator", "fresh-simulator"] where invocation.arguments.has(flag) {
            throw UsageError(description: "setup --\(flag) goes with --worktree: plain setup makes no simulator")
        }
        let bundles = try Self.bundlesChoice(in: invocation)
        let existing = try? String(contentsOf: context.project.mobileBuildMCPConfig, encoding: .utf8)
        let chosenContainer = Self.chosenContainer(existing, in: context)
        let named = try invocation.arguments["container"] ?? chosenContainer ?? Self.container(in: context)
        let kept = chosenContainer == SetupChoices.Picks.spelled(named, root: context.project.root, home: context.machine.home) ? chosenContainer : nil
        let container = kept ?? named
        var chosen = kept == nil ? nil : existing.flatMap(SetupChoices.Picks.chosen(in:))
        if let app = invocation.arguments["app-scheme"], app != chosen?.appScheme { chosen?.bundleID = nil }
        let before: [String: String] = chosen.map { [
            "test-simulator": $0.testSimulator, "app-simulator": $0.appSimulator, "app-scheme": $0.appScheme,
            "bundle-id": $0.bundleID, "ui-scheme": $0.uiScheme, "test-scheme": $0.testScheme,
        ].compactMapValues { $0 } } ?? [:]
        func mcs(_ option: String) -> String? { Self.mcsKeys[option].flatMap { context.machine.value("MCS_RESOLVED_\($0)") } }
        func answer(_ option: String) -> String? {
            if let given = invocation.arguments[option] { return given.isEmpty ? nil : given }
            return before[option] ?? mcs(option)
        }
        let catalog = await SimulatorCatalog.load(using: context.runner, choosingADefault: answer("test-simulator") == nil)
        guard let testSimulator = answer("test-simulator") ?? catalog.defaultIPhone else {
            throw UsageError(description: "no iPhone simulator installed: add one in Xcode, or pass --test-simulator")
        }
        var answers = ProfileAnswers(
            container: container,
            testSimulator: testSimulator,
            appSimulator: answer("app-simulator"),
            appScheme: answer("app-scheme"),
            bundleID: answer("bundle-id"),
            uiTestScheme: answer("ui-scheme"),
            testScheme: answer("test-scheme")
        )
        answers.debuggerBackend = invocation.arguments["debugger-backend"] ?? existing.flatMap(ConfigRenderer.debuggerBackend(in:))
        // Said only once the config is written, since a kept config ignores them.
        var notes: [String] = []
        if answers.testScheme == nil {
            let ask = "pass --test-scheme <name> to add the unit profile"
            switch TestSchemes.choose(in: URL(fileURLWithPath: ConfigRenderer.resolved(container, root: context.project.root, home: context.machine.home)), preferring: answers.appScheme) {
            case .scheme(let scheme):
                answers.testScheme = scheme
                notes.append("xcrew: unit tests run with the \(scheme) scheme (--test-scheme <name> picks another)")
            case .several(let schemes):
                notes.append("xcrew: several schemes tie for the most unit-test targets (\(schemes.joined(separator: ", "))): \(ask)")
            case .unknown(let schemes):
                notes.append("xcrew: couldn't tell whether these schemes run unit tests (\(schemes.joined(separator: ", "))): \(ask)")
            case .none:
                break
            }
        }
        let simulatorIDs = [answers.testSimulator, answers.appSimulator].reduce(into: [String: String]()) { ids, name in
            ids[name] = catalog.udid(of: name)
        }
        let installed = catalog.iPhoneNames.joined(separator: ", ")
        let missing = [(answers.testSimulator, "test-simulator"), (answers.appSimulator, "app-simulator")].filter { simulatorIDs[$0.0] == nil }
        if !catalog.devices.isEmpty, !missing.isEmpty {
            let runtimes = Data(await context.runner.run("xcrun", "simctl", "list", "runtimes", "--json").stdout.utf8)
            var named: Set<String> = []
            for (name, option) in missing where named.insert(name).inserted {
                let add = SimulatorCatalog.createCommand(for: name, runtimes: runtimes).map { "create it with \($0)" } ?? "add it in Xcode"
                notes.append(installed.isEmpty
                    ? "xcrew: no simulator named \(name) is installed, and no iPhone simulator is: \(add)"
                    : "xcrew: no simulator named \(name) is installed (installed iPhones: \(installed)): \(add), or rerun with --\(option) and one of those")
            }
        }
        var carried = existing.map(CarriedDefaults.init) ?? CarriedDefaults()
        carried.keepsSessionState = !invocation.arguments.has("force")
        let carriedKeys = carried.keys(for: answers.profileNames)
        if !carriedKeys.isEmpty, ConfigWriter.changedSinceWritten(context.project) {
            notes.append("xcrew: carried \(carriedKeys.joined(separator: ", ")) from the old config into " + (answers.profileNames.isEmpty ? "the session defaults" : "each profile"))
        }
        // Recorded first: outside git it can't be, and setup then writes nothing.
        try await bundles?.write(for: context.project, using: context.runner)
        let outcome = try ConfigWriter.write(answers, to: context.project, simulatorIDs: simulatorIDs, carried: carried, force: invocation.arguments.has("force"), now: context.machine.now())
        Self.report(outcome, in: invocation, written: notes + ["xcrew: wrote .mobilebuildmcp/config.yaml for \(answers.container)"])
        if let bundles { invocation.print(Self.bundlesLine(bundles)) }
        if answers.appScheme == nil {
            invocation.print("xcrew: no app profile yet; /xcrew:setup adds the app and UI-test profiles from your schemes")
        }
        if let unsigned = await UnsignedAgents.note(using: context.runner) { invocation.print(unsigned) }
        await Self.keepOutOfGit(in: invocation)
        return 0
    }

    /// What the setup form offers, for the container named or the one setup would build; when setup can't tell which,
    /// the containers there are, with why.
    func choices(_ invocation: Invocation) async throws -> Int32 {
        let context = invocation.context
        guard Set(invocation.arguments.values.keys).isSubset(of: ["container"]), invocation.arguments.flags == ["choices"] else {
            throw UsageError(description: "setup --choices takes no option but --container: it writes nothing")
        }
        let existing = try? String(contentsOf: context.project.mobileBuildMCPConfig, encoding: .utf8)
        var container = invocation.arguments["container"] ?? Self.chosenContainer(existing, in: context), problem: String?
        if container == nil {
            do { container = try Self.container(in: context) } catch let error as UsageError { problem = error.description }
        }
        async let catalog = SimulatorCatalog.load(using: context.runner, choosingADefault: true)
        async let checkout = Worktree.checkout(of: context.project, using: context.runner)
        async let bundles = FinishedTestBundlesChoice.read(for: context.project, using: context.runner)
        var choices = SetupChoices.read(container: container, containers: context.project.layout(.anywhereButHome).containers, containerProblem: problem, in: context.project, home: context.machine.home, catalog: await catalog)
        if await checkout != nil { choices.worktree = true }
        choices.finishedTestBundles = await bundles
        // mcs's answers are what setup writes with no option, unless the config's profiles hold the person's own.
        func mcs(_ option: String) -> String? { Self.mcsKeys[option].flatMap { context.machine.value("MCS_RESOLVED_\($0)") } }
        if existing.map({ ConfigRenderer.profiles(in: $0).names.isEmpty }) ?? true {
            choices.picks.appScheme = mcs("app-scheme") ?? choices.picks.appScheme
            choices.picks.uiScheme = mcs("ui-scheme") ?? choices.picks.uiScheme
            choices.picks.testScheme = mcs("test-scheme") ?? choices.picks.testScheme
            choices.picks.bundleID = mcs("bundle-id") ?? choices.picks.bundleID
            if existing == nil { choices.picks.testSimulator = mcs("test-simulator") ?? choices.picks.testSimulator }
        }
        invocation.print(String(decoding: try JSONEncoder.sorted.encode(choices), as: UTF8.self))
        return 0
    }

    /// What setup did with the config: kept as it was, with what `--force` would do, or written, with `written`'s lines.
    /// Written, it names the `session_set_defaults` calls that give a running MobileBuildMCP its session defaults, and
    /// asks for a restart only when the part those can't set changed, as the writer says.
    static func report(_ outcome: ConfigWriter.Outcome, in invocation: Invocation, written: [String]) {
        switch outcome {
        case .keptEdited:
            invocation.print("xcrew: .mobilebuildmcp/config.yaml was edited after xcrew wrote it; left as is (--force replaces it, keeping a backup)")
        case .keptUnmanaged:
            invocation.print("xcrew: .mobilebuildmcp/config.yaml exists and xcrew didn't write it; left as is (--force replaces it, keeping a backup)")
        case let .written(backup, serverChanged):
            if let backup { invocation.print("xcrew: kept the old config as \(backup.lastPathComponent)") }
            written.forEach(invocation.print)
            let project = invocation.context.project
            let calls = (try? String(contentsOf: project.mobileBuildMCPConfig, encoding: .utf8)).map { LiveDefaults.calls(in: $0, root: project.root, home: invocation.context.machine.home) } ?? []
            if !calls.isEmpty {
                invocation.print("xcrew: a running MobileBuildMCP takes these session defaults without a restart, one call each:")
                calls.forEach { invocation.print("  " + $0) }
            }
            if serverChanged { invocation.print(Self.restartLine) }
        }
    }

    /// The choice `--finished-test-bundles` names, if any.
    static func bundlesChoice(in invocation: Invocation) throws -> FinishedTestBundlesChoice? {
        try invocation.arguments["finished-test-bundles"].map { given in
            guard let choice = FinishedTestBundlesChoice(rawValue: given) else { throw UsageError(description: "--finished-test-bundles takes keep or drop") }
            return choice
        }
    }

    /// What setup says it recorded for `--finished-test-bundles`.
    static func bundlesLine(_ choice: FinishedTestBundlesChoice) -> String {
        switch choice {
        case .drop: "xcrew: after each test run, the older test runs' own test products are deleted and the newest kept, in every checkout of this repository"
        case .keep: "xcrew: test runs' products are kept, until MobileBuildMCP's own sweep removes them"
        }
    }

    /// The line setup prints when the config changed what MobileBuildMCP reads only when it launches; the setup form tells
    /// it by how it begins.
    static let restartLine = "xcrew: restart Claude Code for the config's tool groups and server settings; builds and tests don't wait for it"

    /// The config names this Mac's simulators by ID, and DerivedData may live beside it, so it never belongs in the
    /// repository: kept out through the exclude file every worktree of it shares.
    static func keepOutOfGit(in invocation: Invocation) async {
        let context = invocation.context
        if await GitExclusion.exclude(".mobilebuildmcp/", in: context.project, using: context.runner) == .added {
            invocation.print("xcrew: kept .mobilebuildmcp/ out of git (in .git/info/exclude, which isn't committed)")
        }
    }

    /// A linked worktree's config, from its main checkout's: the same profiles and schemes, with an absolute path the
    /// main checkout uses left out, so the worktree's builds don't share its DerivedData, and unless `--no-simulator`,
    /// simulators of its own; none while a config setup won't replace keeps its own.
    func worktree(_ invocation: Invocation) async throws -> Int32 {
        if invocation.arguments.has("auto") { return try await autoWorktree(invocation) }
        let context = invocation.context
        guard Set(invocation.arguments.values.keys).isSubset(of: ["finished-test-bundles"]) else {
            throw UsageError(description: "setup --worktree takes no option but --force, --no-simulator, --fresh-simulator, --auto and --finished-test-bundles: the profiles are the main checkout's")
        }
        let bundles = try Self.bundlesChoice(in: invocation)
        if invocation.arguments.has("no-simulator"), invocation.arguments.has("fresh-simulator") {
            throw UsageError(description: "setup --worktree takes --no-simulator or --fresh-simulator, not both")
        }
        guard let checkout = await Worktree.checkout(of: context.project, using: context.runner) else {
            throw UsageError(description: "setup --worktree runs in a linked git worktree; this is a main checkout, or not in git")
        }
        let main = checkout.main.appending(path: checkout.prefix)
        guard let yaml = try? String(contentsOf: Project(root: main).mobileBuildMCPConfig, encoding: .utf8) else {
            let setup = CLICommand(on: invocation.context.machine)("setup")
            invocation.print("xcrew: the main checkout (\(main.path)) has no .mobilebuildmcp/config.yaml; `\(setup)` there, or plain `\(setup)` here, writes one")
            return 1
        }
        var (config, leftOut) = Worktree.config(from: yaml, main: main)
        let force = invocation.arguments.has("force")
        var simulators: [String] = []
        if !invocation.arguments.has("no-simulator"), force || ConfigWriter.keeping(context.project) == nil {
            (config, simulators, _) = await Self.simulators(for: config, checkout: checkout, fresh: invocation.arguments.has("fresh-simulator"), in: context)
        }
        try await bundles?.write(for: context.project, using: context.runner)
        let outcome = try ConfigWriter.write(config, to: context.project, force: force, now: context.machine.now())
        Self.report(outcome, in: invocation, written: Self.worktreeLines(main: main, leftOut: leftOut) + simulators)
        if let bundles { invocation.print(Self.bundlesLine(bundles)) }
        await Self.keepOutOfGit(in: invocation)
        return 0
    }

    /// `--worktree --auto`, which the server's launcher runs with `--no-simulator` and a session's start without: the
    /// main checkout's config, copied only as `WorktreeAutoSetup.step` allows, silently when there's nothing to do. The
    /// launcher's copy is marked, so a later start gives it simulators of its own; a copy written with any it couldn't
    /// make stays marked, and each start says why until one can.
    func autoWorktree(_ invocation: Invocation) async throws -> Int32 {
        let context = invocation.context
        guard invocation.arguments.values.isEmpty, invocation.arguments.flags.isSubset(of: Self.autoTakes.union(["worktree", "auto"])) else {
            throw UsageError(description: "setup --worktree --auto takes only --no-simulator")
        }
        let giving = !invocation.arguments.has("no-simulator")
        guard let checkout = await Worktree.checkout(of: context.project, using: context.runner) else { return 0 }
        let main = Project(root: checkout.main.appending(path: checkout.prefix))
        guard let step = WorktreeAutoSetup.step(worktree: context.project, main: main), giving || step == .copy,
              let yaml = try? String(contentsOf: main.mobileBuildMCPConfig, encoding: .utf8)
        else { return 0 }
        var (config, leftOut) = Worktree.config(from: yaml, main: main.root)
        var simulators: [String] = [], notMade: [String] = []
        if giving { (config, simulators, notMade) = await Self.simulators(for: config, checkout: checkout, fresh: false, in: context) }
        let copied = !giving || !notMade.isEmpty
        if step == .giveSimulators, config == (try? String(contentsOf: context.project.mobileBuildMCPConfig, encoding: .utf8)) {
            if !copied { try? FileManager.default.removeItem(at: context.project.copiedMarker) }
            notMade.forEach(invocation.print)
            return 0
        }
        let outcome = try ConfigWriter.write(config, to: context.project, copied: copied, now: context.machine.now())
        Self.report(outcome, in: invocation, written: Self.worktreeLines(main: main.root, leftOut: leftOut) + simulators)
        await Self.keepOutOfGit(in: invocation)
        return 0
    }

    /// `config` with simulators of the worktree's own, made or found again, what setup says of them, and what it says of
    /// those it couldn't make.
    static func simulators(for config: String, checkout: (main: URL, prefix: String), fresh: Bool, in context: CheckContext) async -> (yaml: String, lines: [String], notMade: [String]) {
        let worktreeTop = checkout.prefix.split(separator: "/").reduce(context.project.root) { folder, _ in folder.deletingLastPathComponent() }
        let record = await WorktreeSimulatorRecord.file(for: worktreeTop, using: context.runner)
        let current = context.machine.files.data(at: context.project.mobileBuildMCPConfig).map { String(decoding: $0, as: UTF8.self) }
        return await WorktreeSimulator.make(for: worktreeTop, main: checkout.main, config: config, current: current, fresh: fresh, record: record, using: context.runner)
    }

    /// What setup says of a worktree's config it wrote from the main checkout's, at `main`.
    static func worktreeLines(main: URL, leftOut: [(key: String, path: String)]) -> [String] {
        ["xcrew: wrote .mobilebuildmcp/config.yaml from the main checkout's (\(main.path))"]
            + leftOut.map { "xcrew: left out \($0.key) \($0.path), which the main checkout uses: this worktree's builds go in a DerivedData of its own" }
    }
}
