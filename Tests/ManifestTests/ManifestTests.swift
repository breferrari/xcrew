import Foundation
import Testing
@testable import XcrewCLI
@testable import XcrewCore
import XcrewTestSupport

/// The plugin, the mcs techpack and the Swift code each name the same things: hooks, tools,
/// checks, prompts. These tests keep them in step, so a change in one place can't leave another
/// install path silently stale.
@Suite struct ManifestTests {
    /// The CLI as the skills run it: by the path Claude Code fills in, since the Bash tool has no plugin folder on its `PATH`.
    static let launcher = #""${CLAUDE_PLUGIN_ROOT}/libexec/xcrew""#

    static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func text(_ path: String) throws -> String {
        try String(contentsOf: Self.repository.appending(path: path), encoding: .utf8)
    }

    func json(_ path: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(text(path).utf8)) as? [String: Any])
    }

    // MARK: Commands

    /// A skill named like the plugin takes the bare `/<plugin>` command, and Claude Code then
    /// refuses the mod's `$.command.register` for it at every session start.
    @Test func noSkillTakesTheModsCommand() throws {
        let plugin = try #require(try json(".claude-plugin/plugin.json")["name"] as? String)
        let skills = try FileManager.default.contentsOfDirectory(atPath: Self.repository.appending(path: "skills").path)
        #expect(!skills.contains(plugin))
        let mod = try text("hooks/mod/command.ts")
        #expect(mod.contains("name: '\(plugin)'"))
    }

    /// Every subcommand `/xcrew` lists in its usage is one it takes, answers, and has a row for in the README's commands.
    @Test func everyXcrewSubcommandIsTakenAnsweredAndInTheReadme() throws {
        let mod = try text("hooks/mod/command.ts")
        let usage = mod.matches(of: #/'/xcrew (\w+) /#).map { String($0.1) }
        let listed = try #require(mod.firstMatch(of: /const SUBCOMMANDS = \[([^\]]+)\]/)?.1)
        let taken = listed.matches(of: /'(\w+)'/).map { String($0.1) }
        let register = try text("hooks/mod/register.ts")
        let readme = try text("README.md")
        #expect(!usage.isEmpty)
        #expect(taken == usage)
        for subcommand in usage {
            #expect(register.contains("subcommand === '\(subcommand)'"), "the mod doesn't answer /xcrew \(subcommand)")
            #expect(readme.contains("| `/xcrew \(subcommand)` |"), "the README has no row for /xcrew \(subcommand)")
        }
    }

    // MARK: Plugin hooks

    /// The spinner text reads like the rest of Claude Code; the hook's name already says it's Xcrew's.
    @Test func hookSpinnersCarryNoPrefix() throws {
        let hooks = try #require(try json("hooks/hooks.json")["hooks"] as? [String: [[String: Any]]])
        let messages = hooks.values.flatMap { $0 }.flatMap { ($0["hooks"] as? [[String: Any]]) ?? [] }.compactMap { $0["statusMessage"] as? String }
        #expect(!messages.isEmpty)
        #expect(messages.allSatisfy { !$0.hasPrefix("xcrew:") && $0.first?.isUppercase == true })
    }

    func handlers(_ event: String) throws -> [[String: Any]] {
        let hooks = try #require(try json("hooks/hooks.json")["hooks"] as? [String: [[String: Any]]])
        return try #require(hooks[event]).flatMap { ($0["hooks"] as? [[String: Any]]) ?? [] }
    }

    func hook(_ event: String) throws -> (matcher: String?, command: String) {
        let hooks = try #require(try json("hooks/hooks.json")["hooks"] as? [String: [[String: Any]]])
        let group = try #require(hooks[event]?.first)
        let handler = try #require((group["hooks"] as? [[String: Any]])?.first)
        return (group["matcher"] as? String, try #require(handler["command"] as? String))
    }

    /// The groups of a hook event, by matcher, each with its handlers' commands and whether each runs in the background.
    func groups(_ event: String) throws -> [(matcher: String?, commands: [String?], async: [Bool?])] {
        let hooks = try #require(try json("hooks/hooks.json")["hooks"] as? [String: [[String: Any]]])
        return try #require(hooks[event]).map { group in
            let handlers = (group["hooks"] as? [[String: Any]]) ?? []
            return (group["matcher"] as? String, handlers.map { $0["command"] as? String }, handlers.map { $0["async"] as? Bool })
        }
    }

    /// Every start briefs, through the CLI when a build is there, and through the late start, run in the background, when
    /// it had to wait for one (docs/findings.md, *The session hooks*). A start that begins a session, new or resumed, also
    /// gives a linked worktree its setup, in the background; a `/clear` or a compaction, later in a session it already
    /// ran in, doesn't.
    @Test func sessionStartBriefsThroughTheCLIOrLateAndSetsUpAWorktreeAtStartup() async throws {
        let start = try groups("SessionStart")
        #expect(start.map(\.matcher) == [nil, "startup|resume"])
        #expect(start.first?.commands == [#""${CLAUDE_PLUGIN_ROOT}/libexec/xcrew" hook session-start"#, #""${CLAUDE_PLUGIN_ROOT}/libexec/xcrew" hook session-start --late"#])
        #expect(start.first?.async == [nil, true])
        #expect(start.last?.commands == [#""${CLAUDE_PLUGIN_ROOT}/libexec/xcrew" hook worktree-setup"#])
        #expect(start.last?.async == [true])
    }

    /// Every hook the plugin's command handlers name is one the CLI takes.
    @Test func everyCommandHookIsOneTheCLITakes() throws {
        let named = try ["SessionStart", "SessionEnd"].flatMap(handlers).compactMap { $0["command"] as? String }.compactMap { $0.firstMatch(of: /\ hook ([a-z-]+)/)?.1 }
        #expect(!named.isEmpty)
        for hook in named { #expect(HookCommand.Hook(rawValue: String(hook)) != nil, "\(hook)") }
    }

    /// The command hooks run at a session's start (the briefing, and a worktree's setup) and at its end (the stamp's
    /// removal); no other event.
    @Test func theCommandHooksAreSessionStartAndSessionEnd() async throws {
        let hooks = try #require(try json("hooks/hooks.json")["hooks"] as? [String: Any])
        #expect(Set(hooks.keys) == ["SessionStart", "SessionEnd"])
        #expect(try hook("SessionEnd").command == #""${CLAUDE_PLUGIN_ROOT}/libexec/xcrew" hook session-end"#)
    }

    /// No hook carries a time of xcrew's: Claude Code's own limits govern (docs/findings.md, *The session hooks*).
    @Test func noHookCarriesATimeOfItsOwn() throws {
        for event in ["SessionStart", "SessionEnd"] {
            for handler in try handlers(event) {
                #expect(handler["timeout"] == nil, "\(event) names a timeout")
                #expect(!((handler["command"] as? String) ?? "").contains("XCREW_WITHIN_MS"), "\(event) names a deadline")
            }
        }
    }

    /// The shim's session end names a stamp's folder as SessionStamp does: by the id's letters, digits, `-` and `_`.
    @Test func theShimNamesASessionsStampAsTheCLIDoes() throws {
        let shim = try text("libexec/xcrew")
        #expect(shim.contains("tr -cd 'A-Za-z0-9_-'"))
        #expect(shim.contains(#"mv "$cache/sessions/$session" "$aside""#))
        let stamp = try text("Sources/XcrewCore/Hooks/SessionStamp.swift")
        #expect(stamp.contains(#"$0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_")"#))
        #expect(shim.contains(#"printf '%s' "${named:-_}""#) && stamp.contains(#"name.isEmpty ? "_" : name"#))
        #expect(stamp.contains(#"cacheFolder.appending(path: "sessions/\(fileName(session))")"#))
    }

    /// The first mcs that turns on auto-update for a marketplace it registers.
    @Test func techpackAndReadmeNameTheSameMinimumMCS() throws {
        let required = try #require(try text("techpack.yaml").firstMatch(of: /\nminMCSVersion: "([^"]+)"/)?.1)
        let named = try #require(try text("README.md").firstMatch(of: /\[mcs CLI\]\([^)]*\) (\d{4}\.\d{1,2}\.\d{1,2}) or later/)?.1, "the README no longer says \"[mcs CLI](…) <version> or later\"; this test reads the version there")
        #expect(String(required) == "2026.10.30")
        #expect(named == required)
    }

    /// The oldest Claude Code a field report confirms, whose changelog shows `tool.run`, which the mod hooks: a build that
    /// doesn't know it refuses the whole module (docs/findings.md, *Claude Code checks a call after the project's hooks ran*).
    @Test func pluginAndReadmeNameTheSameMinimumClaudeCode() throws {
        let engines = try #require(try json(".claude-plugin/plugin.json")["engines"] as? [String: String])
        let required = try #require(engines["claude-code"]?.firstMatch(of: /^>=(\d+\.\d+\.\d+)$/)?.1)
        let named = try #require(try text("README.md").firstMatch(of: /\[Claude Code\]\([^)]*\) (\d+\.\d+\.\d+) or later/)?.1, "the README no longer says \"[Claude Code](…) <version> or later\"; this test reads the version there")
        #expect(String(required) == "2.1.333")
        #expect(named == required)
    }

    @Test func hooksLoadTheMod() async throws {
        let modules = try #require(try json("hooks/hooks.json")["modules"] as? [String])
        #expect(modules == ["./mod/register.ts"])
        #expect(FileManager.default.fileExists(atPath: Self.repository.appending(path: "hooks/mod/register.ts").path))
    }

    /// mcs reads `techpack.yaml` strictly: a plain value holding `: ` is not valid YAML, and the whole
    /// pack fails to load. CI has no mcs to validate with, so this catches the usual way it breaks.
    @Test func techpackValuesWithAColonAreQuoted() throws {
        let unquoted = try text("techpack.yaml").components(separatedBy: "\n").filter {
            $0.contains(#/^\s*(?:- )?[\w-]+: (?!["'|>]).*: /#)
        }
        #expect(unquoted == [])
    }

    /// `xcrew affected` writes the JSON the mod's `Affected` type reads: every key it writes, a scheme's too, is one the
    /// type names, so a rename on one side can't leave the other reading nothing.
    @Test func affectedsAnswerIsTheShapeTheModReads() throws {
        let type = try #require(try text("hooks/mod/affected.ts").firstMatch(of: /export type Affected = \{(.+)\}\n/)).output.1
        let scheme = TestSchemes.Scheme(name: "Feature", container: "Feature.xcodeproj", targets: ["FeatureTests"])
        let answer = AffectedCommand.Answer(base: "origin/main", changed: ["a"], selections: ["FeatureTests"], runAll: "r", suite: 2, schemes: [scheme], uiSelections: ["AppUITests"])
        let keys = { (value: any Encodable) throws -> [String] in
            try (JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any] ?? [:]).keys.sorted()
        }
        let schemeType = try #require(type.firstMatch(of: /schemes\?: \{([^}]+)\}/)).output.1
        for key in try keys(answer) { #expect(type.contains("\(key)?:"), "the mod's Affected type doesn't read \(key)") }
        for key in try keys(scheme) { #expect(schemeType.contains("\(key): "), "the mod's Affected type doesn't read a scheme's \(key)") }
    }

    // MARK: MCP servers

    /// The failover note names only Xcode MCP tools the mod classifies, with the kind the note gives them.
    @Test(arguments: [("BuildProject", "build"), ("RunAllTests", "test")])
    func theFailoverNoteNamesToolsTheModKnows(tool: String, kind: String) throws {
        #expect(SessionBriefing.failoverNote(reason: "", cli: .bare).contains("`\(tool)`"))
        #expect(try text("hooks/mod/tools.test.ts").contains("['mcp__xcode__\(tool)', '\(kind)']"))
    }

    /// The app-scheme notes name Xcode MCP tools the mod knows: the run a failed-launch note follows is one the mod reports
    /// as a run, and the switch is one whose answer it reads the scheme from.
    @Test func theAppSchemeNotesNameToolsTheModKnows() throws {
        let scheme = AppScheme(name: "App", resetsOnRegenerate: false)
        for note in [scheme.briefingNote, scheme.failedLaunchNote] {
            #expect(note.contains("`RunProject`"), "\(note)")
            #expect(note.contains("`XcodeSwitchScheme`"), "\(note)")
        }
        #expect(try text("hooks/mod/tools.test.ts").contains("['mcp__xcode__RunProject', 'run']"))
        #expect(try text("hooks/mod/mod.test.ts").contains("'mcp__xcode__XcodeSwitchScheme'"))
    }

    /// The mod clears its stale mark on each command the CLI names for regenerating, as its tests feed it.
    @Test(arguments: [ProjectLayout.Generator.tuist, .xcodeGen], ["", "ios"])
    func theModRecognisesEachGenerateCommand(generator: ProjectLayout.Generator, path: String) throws {
        let manifests = ProjectLayout.Manifests(generator: generator, folder: URL(fileURLWithPath: "/"), path: path)
        let commands = generator == .tuist ? [manifests.generateCommand, manifests.installAndGenerateCommand] : [manifests.generateCommand]
        for command in commands {
            #expect(try text("hooks/mod/tools.test.ts").contains("'\(command)'"), "\(command)")
        }
    }

    /// After a generate, the mod clears the marks of the app it names, read back from the commands the CLI writes: each is
    /// a case of the mod's parser test, giving back the app's path, or none for the root.
    @Test(arguments: [ProjectLayout.Generator.tuist, .xcodeGen], ["", "ios"])
    func theModReadsTheAppBackFromEachCommand(generator: ProjectLayout.Generator, path: String) throws {
        let manifests = ProjectLayout.Manifests(generator: generator, folder: URL(fileURLWithPath: "/"), path: path)
        let commands = generator == .tuist ? [manifests.generateCommand, manifests.installAndGenerateCommand] : [manifests.generateCommand]
        for command in commands {
            #expect(try text("hooks/mod/tools.test.ts").contains("['\(command)', [\(path.isEmpty ? "undefined" : "'\(path)'")]]"), "\(command)")
        }
    }

    /// The mod asks the CLI about an edit only when the file's name is one a generator reads, as detection names them.
    @Test func theModAsksAboutEveryManifestName() throws {
        let tests = try text("hooks/mod/tools.test.ts")
        for name in ProjectLayout.tuistMarkers.map({ $0 == ProjectLayout.tuistFolder ? "\($0)/Package.swift" : $0 }) + ProjectLayout.tuistManifests + ProjectLayout.xcodeGenMarkers {
            #expect(tests.contains("'/a/\(name)'"), "\(name)")
        }
    }

    /// Every field of a report's concurrency summary is one the mod's type for it names, the per-file counts it gives the
    /// note again by among them.
    @Test func theModsConcurrencyTypeNamesEachFieldTheCLIWrites() throws {
        let summary = try #require(ConcurrencyReport(count: 1, modules: [.init(name: "Kit", count: 1)], files: ["/work/Kit.swift": 1]).summary(.bare))
        let keys = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(summary)) as? [String: Any]).keys
        let type = try #require(try text("hooks/mod/cli.ts").firstMatch(of: /concurrency\?: \{([^}]*)\}/)?.1)
        #expect(keys.sorted() == ["count", "files", "note"])
        for key in keys { #expect(type.contains(" \(key): "), "cli.ts's Report.concurrency doesn't name `\(key)`") }
    }

    /// Every field of a report the CLI writes is one the mod's type for it names: a field it doesn't name is one the mod
    /// never reads.
    @Test func theModsReportTypeNamesEachFieldTheCLIWrites() throws {
        var report = Report(ok: false, detail: "d", durationMs: 1, tests: 1, failures: [], result: "r", notes: ["n"], repeated: [], passed: [], isUnread: true, bundle: "/b.xcresult", pinNote: "p", pin: "26.5 (.xcode-version)", cause: "c")
        report.scheme = "App"
        let keys = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any]).keys
        let type = try #require(try text("hooks/mod/cli.ts").firstMatch(of: /export type Report = \{([\s\S]*?)\n\}/)?.1)
        for key in keys { #expect(type.contains("  \(key)?:") || type.contains("  \(key):"), "cli.ts's Report doesn't name `\(key)`") }
    }

    /// Every key a report's reading or pin note is written under is one the mod's type for a report names: the states
    /// exclude each other, so no one report writes them all.
    @Test(arguments: [Report.Reading.unread(task: "k4q5tm9v2"), .verdictOnly])
    func theModsReportTypeNamesEachStatesKeys(reading: Report.Reading) throws {
        let report = Report(ok: false, failures: [], notes: [], reading: reading, xcodePinNote: .init(note: "p", pin: "26.5 (.xcode-version)"))
        let keys = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any]).keys
        let type = try #require(try text("hooks/mod/cli.ts").firstMatch(of: /export type Report = \{([\s\S]*?)\n\}/)?.1)
        for key in keys { #expect(type.contains("  \(key)?:") || type.contains("  \(key):"), "cli.ts's Report doesn't name `\(key)`") }
    }

    /// Every field of a passed test the CLI lists is one the mod's type for it names: the ledger matches a red by them.
    @Test func theModsPassedTypeNamesEachFieldTheCLIReports() throws {
        let passed = PassedTest(test: "Suite/test", target: "AppTests")
        let keys = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(passed)) as? [String: Any]).keys
        let type = try #require(try text("hooks/mod/cli.ts").firstMatch(of: /export type Passed = \{([^}]*)\}/)?.1)
        for key in keys { #expect(type.contains(" \(key)?:") || type.contains(" \(key):"), "cli.ts's Passed doesn't name `\(key)`") }
    }

    /// Every field of a flaky mark `xcrew flaky` answers is one the mod's type for it names, and every field the mod's
    /// ledger keeps of it is one the evidence reads back: the ledger turns a flaky test green by them.
    @Test func theModsFlakyMarkTypeNamesEachFieldTheCLIAnswers() throws {
        let keys = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(FlakyMark(test: "Suite/test", failed: 1, runs: 5, passes: 0))) as? [String: Any]).keys
        let type = try #require(try text("hooks/mod/cli.ts").firstMatch(of: /export type FlakyMark = \{([^}]*)\}/)?.1)
        for key in keys { #expect(type.contains(" \(key)?:") || type.contains(" \(key):"), "cli.ts's FlakyMark doesn't name `\(key)`") }
    }

    /// The mod reads `xcrew gone`'s answer by the key it encodes: renamed on one side, nothing would ever be dropped.
    @Test func theModReadsGonesAnswerByItsKey() throws {
        let keys = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(GoneCommand.Answer(gone: ["/a"]))) as? [String: Any]).keys
        let reader = try #require(try text("hooks/mod/cli.ts").firstMatch(of: /export function goneOf[\s\S]*?\n}/)?.0)
        #expect(Array(keys) == ["gone"])
        for key in keys { #expect(reader.contains("{ \(key)?: unknown }") && reader.contains(".\(key)"), "cli.ts's goneOf doesn't read `\(key)`") }
    }

    /// The ledger, `/xcrew flaky` and the evidence say what the passes needed are in the same words.
    @Test func theModAndTheEvidenceSayWhatThePassesNeededAreAlike() throws {
        let said = try #require(try text("hooks/mod/ledger.ts").firstMatch(of: /export const PASSES_NEEDED = '([^']*)'/)?.1)
        #expect(String(said) == FlakyMark.neededMeaning)
    }

    /// The ledger, the card, `/xcrew flaky` and the evidence's still-red line say where a flaky test's passes come from
    /// in the same words.
    @Test func theModAndTheEvidenceSayWherePassesComeFromAlike() throws {
        let said = try #require(try text("hooks/mod/ledger.ts").firstMatch(of: /export const PASSES_COUNTED = '([^']*)'/)?.1)
        #expect(String(said) == FlakyMark.passesCountedFrom)
    }

    /// The ledger and the evidence's still-red line say a red test wasn't in the newest run of its scope in the same words.
    @Test func theModAndTheEvidenceSayARedTestWasntInTheNewestRunAlike() throws {
        let said = try #require(try text("hooks/mod/ledger.ts").firstMatch(of: /export const NOT_IN_NEWEST = '([^']*)'/)?.1)
        #expect(String(said) == EvidencePack.notInNewestRun)
    }

    /// Every option the mod sends `xcrew report` is one the command takes: one it doesn't is a usage error, which the mod
    /// reads as a report it couldn't get, and the ledger records nothing.
    @Test func everyOptionTheModSendsReportIsOneItTakes() throws {
        let body = try #require(try text("hooks/mod/cli.ts").firstMatch(of: /export function reportArgs\([^)]*\): string\[\] \{\n([^\n]*)\n\}/)?.1)
        let sent = body.matches(of: /'--([a-z-]+)'/).map { String($0.1) }
        #expect(!sent.isEmpty)
        let command = ReportCommand()
        for option in sent { #expect(command.flags.contains(option) || command.valuedOptions.contains(option), "report doesn't take --\(option)") }
    }

    /// Every field of a failure the CLI reports is one the mod's type for it names: a field it doesn't name is one the
    /// ledger and the pane never read.
    @Test func theModsFailureTypeNamesEachFieldTheCLIReports() throws {
        let failure = ToolOutput.Failure(title: "T", message: "M", where: "W", isTest: true, images: ["/i.png"], moreImages: "and 1 more image in /f", target: "AppTests")
        let keys = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(failure)) as? [String: Any]).keys
        let items = try #require(try text("types/index.d.ts").firstMatch(of: /items: \{([^}]*)\}\[\]/)?.1)
        for key in keys {
            #expect(items.contains("\(key)?:") || items.contains("\(key):"), "types/index.d.ts doesn't name `\(key)`")
        }
    }

    /// The mod asks about an edit inside each bundle the CLI counts as an Xcode container, and inside Tuist's `Derived`
    /// folder, as the mod's tests feed its name filter.
    @Test func theModAsksAboutEveryFolderAGeneratorWrites() throws {
        let tests = try text("hooks/mod/tools.test.ts")
        for folder in Project.containerExtensions.map({ "App\($0)" }) + [ProjectLayout.derivedFolder] {
            #expect(tests.contains("'/a/\(folder)/"), "\(folder)")
        }
    }

    /// The routing rules say how a test run and an app launch take another language and region, through the arguments
    /// MobileBuildMCP passes on: `test_sim`'s `extraArgs` to `xcodebuild`, `build_run_sim`'s and `launch_app_sim`'s
    /// `launchArgs` to the app.
    @Test func routingNamesHowToRunInAnotherLanguageAndRegion() throws {
        let routing = try text("context/routing.md")
        #expect(routing.contains("`\"-testLanguage\", \"de\", \"-testRegion\", \"DE\"` in `test_sim`'s `extraArgs`"))
        #expect(routing.contains("`\"-AppleLanguages\", \"(de)\", \"-AppleLocale\", \"de_DE\"` in `build_run_sim`'s or `launch_app_sim`'s `launchArgs`"))
    }

    /// The routing rules guard DerivedData, deleted only when the person asks, and a harm guard holds anything else of the
    /// person's alike. A text that hands Claude a command deleting a folder of theirs or stopping a process that may be
    /// their build says it's theirs to agree to, right before the command, which ends the text so nothing of the
    /// sentence around it is copied into it. The commands matched are docs/findings.md's *Commands that remove the
    /// person's data*.
    @Test func aCommandThatRemovesOrStopsThePersonsWorkIsTheirsToAgreeTo() throws {
        #expect(try text("context/routing.md").contains("never delete it unless the person asks"))
        let condition = /so it's the person's to agree to:\s+/
        let destructive = /\b(?:rm -[a-zA-Z]*[rR]|kill(?:all)? |pkill |simctl (?:delete|erase) |(?:brew|npm|xcodes) uninstall |defaults (?:write|delete) |xcode-skills --force)|--delete(?![\w-])/
        let removing = try toldWhole().filter { $0.contains(destructive) }
        #expect(removing.count >= 12, "fewer texts to Claude give a command that removes something than this test was written for: \(removing)")
        for text in removing {
            let command = try #require(text.firstMatch(of: condition), "no condition before the command: \(text)").range.upperBound
            #expect(text[command...].contains(destructive), "the command comes before its condition: \(text)")
            #expect(!text[command...].contains(". ") && !text.hasSuffix("."), "the command doesn't end the text: \(text)")
        }
        #expect(CorruptModuleCache.fix(derivedData: nil).hasSuffix("That deletes part of DerivedData, so it's the person's to agree to."))
    }

    /// xcrew routes work across its servers; it doesn't prescribe how Claude reports or works. So the words of a rule
    /// ("always", "must", "never", "before", "after") appear in what it tells Claude only in the sentences named here,
    /// each routing work across the servers or guarding the person's work against harm.
    static let prescriptions: [(sentence: String, reason: String)] = [
        ("never delete it unless the person asks", "harm guard: deleting DerivedData throws away the person's build state"),
        ("If errors persist after `clean`, report what you saw instead", "harm guard: the DerivedData rule's alternative"),
        ("their paths never go in the pull request", "harm guard: a local path published in a pull request"),
        ("ask before switching it: that changes their open Xcode", "routing: the failover to the Xcode MCP, which changes the person's open Xcode"),
        ("in a classic project, use it when a new file must join a target", "routing: which tool edits a project's files, the XcodeWrite guard"),
    ]

    /// Every sentence xcrew tells Claude in the routing rules, the session briefing's notes, and the notes a run adds.
    func toldToClaude() throws -> [String] {
        var sentences: [String] = []
        for text in try toldWhole() {
            for line in text.components(separatedBy: "\n") { sentences += line.components(separatedBy: ". ") }
        }
        return sentences
    }

    /// Every text xcrew tells Claude, each whole, as `toldToClaude` splits them into sentences.
    func toldWhole() throws -> [String] {
        let loop = try #require(try text("hooks/mod/loop.ts").firstMatch(of: /export function loopNote[\s\S]*?\n}/)).output
        let setupFact = try #require(try text("hooks/mod/form.ts").firstMatch(of: /export const SETUP_FACT = '([^']*)'/)?.1)
        let concurrencyNote = try #require(ConcurrencyReport(count: 12, modules: [.init(name: "Kit", count: 8), .init(name: "Feature", count: 4)]).summary(.bare)?.note)
        let appScheme = AppScheme(name: "App", resetsOnRegenerate: true)
        // Built in typed parts: one literal of every note overruns the oldest toolchain's type-checker.
        let briefing: [String] = [
            String(setupFact),
            concurrencyNote,
            try text("context/routing.md"),
            SessionBriefing.setupOffer,
            SessionBriefing.deviceHubNote("Xcode 27.2"),
            SessionBriefing.failoverNote(reason: "it isn't installed", cli: .bare),
            String(loop),
            appScheme.briefingNote,
        ]
        let runNotes: [String] = [
            Report.noTestsNote,
            Report.noTestsInBundleNote,
            Report.selectedNoneNote(discovered: 2, plan: nil),
            Report.listedOtherwise("passed"),
            FailureNotes.severalByThatName([TestID(xcresultID: "A/Inner/test()"), TestID(xcresultID: "B/Inner/test()")]),
            Report.reported(TestID(suite: "Inner", name: "test"), matching: [TestID(xcresultID: "A/Inner/test()"), TestID(xcresultID: "B/Inner/test()")]),
            try #require(Report.notFailedInBundleNote([TestID(suite: "Suite", name: "test"), TestID(suite: "Suite", name: "retried"), TestID(suite: "Inner", name: "shared")], results: [TestID(suite: "Suite", name: "retried"): ["Passed"]], ambiguous: [TestID(suite: "Inner", name: "shared")])),
            FlakyMark.neededMeaning,
            FailureNotes.noCrashLog,
            FailureNotes.noCrashLogAlone,
            FailureNotes.lookLine(TestID(suite: "Suite", name: "test"), bundle: "/b.xcresult", cli: .bare),
            Look.appsOnly,
            OutsideScheme.note(targets: ["CoreTests"], scheme: "Feature", other: "Core"),
            OutsideScheme.note(targets: ["CoreTests", "KitTests"], scheme: nil, other: nil),
            ResultBundle.noRepetitionsNote,
            ResultBundle.repetitionsNote([.init(test: "S/t", failed: 2, passed: 3, runs: 5, verdict: .flaky), .init(test: "S/u", failed: 5, passed: 0, runs: 5, verdict: .real)]) ?? "",
            Report.warningsNote([ToolOutput.Warning(message: "unused", path: "/a/A.swift", line: 3)], of: 2) ?? "",
            appScheme.failedLaunchNote,
        ]
        let one = #"{"totalTestCount":5,"expectedFailures":1}"#, two = #"{"totalTestCount":5,"expectedFailures":2}"#
        let expectedFailureNotes: [String?] = [
            ResultBundle.expectedFailuresNote(summary: one, names: ["S/t()"]),
            ResultBundle.expectedFailuresNote(summary: one, knownIssues: ["S/t()"]),
            ResultBundle.expectedFailuresNote(summary: two, names: ["S/t()"], knownIssues: ["S/u()"]),
            ResultBundle.expectedFailuresNote(summary: one),
        ]
        let buildDatabase: [String] = [
            LockedBuildDatabase.free,
            LockedBuildDatabase.unknown,
            LockedBuildDatabase.held(by: ProcessList.Process(id: 42, parent: 1, elapsed: 90, command: "/x/xcodebuild build -destination platform=iOS Simulator,name=iPhone 17", program: "xcodebuild")),
            LockedBuildDatabase.heldElsewhere(by: ProcessList.Process(id: 43, parent: 1, elapsed: 40, command: "/x/SWBBuildService", program: "SWBBuildService")),
        ]
        let toolErrors: [String] = ToolErrorNotes.known.map(\.note)
        let (old, new) = (XcodeInstall(path: "/Applications/Xcode-26.4.app", version: "26.4", build: "17E1"), XcodeInstall(path: "/Applications/Xcode-27.2.app", version: "27.2", build: "27B52"))
        let ci = [CIXcodes.Named(file: ".github/workflows/ci.yml", line: 6, version: "26.3")]
        let unpinned = XcodeSnapshot(installed: [old, new], selected: new, open: [old], pin: nil, launch: nil, isServing: false, ci: ci)
        let pinStarted = XcodeSnapshot(installed: [old, new], selected: new, open: [], pin: ("26.4", ".xcode-version"), launch: nil, isServing: true, ci: ci)
        let pinMissing = XcodeSnapshot(installed: [new], selected: new, open: [], pin: ("25.0", ".xcode-version"), launch: nil, isServing: false, ci: [])
        let xcodeNotes: [String] = XcodeFailureNotes.notes(unpinned) + XcodeFailureNotes.notes(pinStarted)
            + [XcodePinCheck.failureNote(pinMissing, hasXcodes: true), XcodePinCheck.failureNote(pinStarted, hasXcodes: true)].compactMap { $0 }
        let expected = ["xcrew: several Xcodes are installed", "xcrew: the Xcode MCP works through the open", "xcrew: CI uses Xcode", "xcrew: builds use", "xcrew: MobileBuildMCP started without the project's pin"]
        try #require(xcodeNotes.count == expected.count && expected.allSatisfy { start in xcodeNotes.contains { $0.hasPrefix(start) } }, "each snapshot no longer gives the note it's built for: \(xcodeNotes)")
        let simulatorNotes: [String] = [
            WorktreeLeftovers.leftovers(named: "`xcrew · App · old` (its worktree is gone)", udids: ["U1"]),
            WorktreeLeftovers.leftovers(named: "`a` (its worktree is gone), `b` (its runtime is gone)", udids: ["U1", "U2"]),
            WorktreeSimulator.reused(name: "xcrew · App · old", label: "iPhone 18, iOS 27.2", udid: "U1", fresh: true),
            SpaceReport(parts: [.init(title: "Simulator devices", lines: [Space.devicesLine(devices: 5, bytes: 2_400_000_000, unavailable: 1)])]).text,
        ]
        let spaceNotes: [String] = [
            Space.purgeNote,
            SpaceReport(parts: [.init(title: "Xcodes", lines: [Space.xcodeLine("Xcode 26.0: 3.1 GB", bytes: 3_100_000_000, offering: "26.0")])]).text,
            LegacyBinaryCheck.message("/opt/homebrew/bin/xcodebuildmcp"),
            XcodeSkillsCommand.kept(["swiftui", "testing"]),
        ]
        let machineNotes: [String] = simulatorNotes + spaceNotes + [ProjectConfigCheck.legacyFolder("/work/App/.xcodebuildmcp"), ClosedConnection.note, UnsignedAgents.accepted, Why.prefix, CorruptModuleCache.fix(derivedData: nil), CorruptModuleCache.fix(derivedData: "/d"), MissingSimulator.explanation(missing: "iPhone 18")]
        let modTools: [String] = try Self.modTools.map { try toolDescription($0.constant, in: $0.file) }
        let regenerate = try text("hooks/mod/regenerate.ts")
        let staleNotes = Self.exportedNotes(in: regenerate)
        #expect(staleNotes.count >= 5, "the stale notes are read from regenerate.ts")
        return briefing + runNotes + expectedFailureNotes.compactMap { $0 } + buildDatabase + toolErrors + xcodeNotes + machineNotes + modTools + staleNotes
    }

    /// The tools the mod registers for Claude at session start, as `register.ts` lists them: each one's constant, and the
    /// file `register.ts` imports it from.
    static var modTools: [(constant: String, file: String)] {
        get throws {
            let register = try String(contentsOf: repository.appending(path: "hooks/mod/register.ts"), encoding: .utf8)
            let listed = try #require(register.firstMatch(of: /for \(const tool of \[([^\]]*)\]\) await quietly\(\(\) => \$\.tool\.register\(tool\)\)/)?.1)
            return try listed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.map { constant in
                let imported = try #require(register.split(separator: "\n").first { $0.hasPrefix("import {") && $0.contains(" \(constant),") || $0.hasPrefix("import {") && $0.contains(" \(constant) }") })
                let module = try #require(imported.firstMatch(of: /from '\.\/([\w-]+)'/)?.1)
                return (constant, "hooks/mod/\(module).ts")
            }
        }
    }

    /// A mod tool's description, as Claude reads it: the string literals after `description:` in its constant's object,
    /// escaped quotes read as quotes.
    func toolDescription(_ constant: String, in file: String) throws -> String {
        let source = try text(file)
        let object = try #require(source.range(of: "export const \(constant) = {"))
        let body = source[object.upperBound...]
        let end = body.range(of: "\n}")?.lowerBound ?? body.endIndex
        let declared = try #require(body[..<end].range(of: "  description:"))
        let described = body[declared.upperBound..<end]
        let stop = described.range(of: "\n  inputSchema")?.lowerBound ?? described.endIndex
        return described[..<stop].matches(of: /(["'`])((?:\\.|(?!\1).)*)\1/).map { String($0.output.2).replacingOccurrences(of: "\\'", with: "'") }.joined()
    }

    /// The notes a mod file exports, so a new one is read without naming it: each exported function declared to return a
    /// `string`, as a declaration or an arrow, and each exported constant that is a string in any quotes.
    static func exportedNotes(in source: String) -> [String] {
        source.matches(of: /export (?:function \w+\([^)]*\): string \{[\s\S]*?\n}|const \w+ = (?:\([^)]*\): string =>[^\n]*|["'`][^\n]*))/).map { String($0.output) }
    }

    @Test func everyFormOfAnExportedNoteIsRead() {
        let source = "export const QUOTED = 'xcrew: one'\nexport const DOUBLE = \"xcrew: two\"\nexport const arrow = (g: string): string => `xcrew: ${g}`\nexport function declared(): string {\n  return 'xcrew: four'\n}\nexport function flag(): boolean {\n  return true\n}\n"
        #expect(Self.exportedNotes(in: source) == [
            "export const QUOTED = 'xcrew: one'",
            "export const DOUBLE = \"xcrew: two\"",
            "export const arrow = (g: string): string => `xcrew: ${g}`",
            "export function declared(): string {\n  return 'xcrew: four'\n}",
        ])
    }

    @Test func xcrewsNotesPrescribeOnlyRoutingAndHarmGuards() throws {
        let rule = /\b(?:[Aa]lways|[Mm]ust|[Nn]ever|[Bb]efore|[Aa]fter)\b/
        let sentences = try toldToClaude()
        for sentence in sentences {
            // An allowed phrase is taken out first, so it can't carry a rule of its own in with it.
            let rest = Self.prescriptions.reduce(sentence) { $0.replacingOccurrences(of: $1.sentence, with: "") }
            #expect(!rest.contains(rule), "prescribes: \(sentence)")
        }
        // An entry no sentence holds any more is one a rewrite dropped: a harm guard lost, or a stale exception.
        for allowed in Self.prescriptions { #expect(sentences.contains { $0.contains(allowed.sentence) }, "no longer said: \(allowed.sentence)") }
    }

    /// A tool the mod registers: its name, read from `<constant> = {` in `file`, after checking its full name is the one
    /// Claude calls it by, `mcp__<plugin>__<name>`.
    func registeredTool(_ constant: String, in file: String) throws -> String {
        let source = try text(file)
        let plugin = try #require(try json(".claude-plugin/plugin.json")["name"] as? String)
        let name = try #require(try Regex("export const \(constant) = \\{\n  name: '(\\w+)'").firstMatch(in: source)?.output[1].substring.map(String.init))
        #expect(source.contains("export const \(constant)_NAME = 'mcp__\(plugin)__\(name)'"), "\(file)")
        return name
    }

    /// A worktree is set up with one command, in the briefing, the setup skill and the line above the prompt alike.
    @Test func aWorktreeIsSetUpWithOneCommandEverywhere() throws {
        let worktreeLine = try #require(try text("context/routing.md").split(separator: "\n").first { $0.contains("claude --worktree") })
        #expect(worktreeLine.contains("`\(CLICommand.token) \(Worktree.setupArguments)`"), "\(worktreeLine)")
        #expect(!worktreeLine.contains("/xcrew:setup"), "\(worktreeLine)")
        #expect(try text("skills/setup/SKILL.md").contains("`\(Self.launcher) \(Worktree.setupArguments)`"))
    }

    /// The routing rules send Claude to the affected tool before a full test run, by its name, with the guarantee it
    /// gives and when to run everything; the hook answering it matches the name it's registered under.
    @Test func theRoutingRulesAskTheAffectedToolAndNameItsGuarantee() throws {
        let routing = try text("context/routing.md")
        let name = try registeredTool("AFFECTED_TOOL", in: "hooks/mod/affected.ts")
        #expect(routing.contains("`\(name)`"))
        #expect(routing.contains("as the project declares them, nothing more"))
        #expect(routing.contains("run the whole suite"))
    }

    /// Each session's MobileBuildMCP serves its own checkout: the routing rules say another checkout gets a session of its
    /// own, set up there, and that a run started from Bash, the `mobilebuildmcp` CLI's included, is followed by nothing.
    @Test func theRoutingRulesSendAnotherCheckoutToItsOwnSessionAndNameTheCLI() throws {
        let routing = try text("context/routing.md")
        let checkout = try #require(routing.split(separator: "\n").first { $0.contains("claude --worktree <name>") }, "no line names a worktree's own session")
        #expect(checkout.contains("`\(CLICommand.token) \(Worktree.setupArguments)`"), "\(checkout)")
        let bash = try #require(routing.split(separator: "\n").first { $0.contains("through Bash") })
        #expect(bash.contains("`mobilebuildmcp`"), "\(bash)")
        #expect(bash.contains("no timing, ledger or line above the prompt"), "\(bash)")
    }

    /// The routing rules tell Claude the evidence tool exists when it writes a pull request's body, by the name it's
    /// registered under, and that its block, headed as the CLI heads it, is offered, never put in unasked; images only
    /// with the person's agreement.
    @Test func theRoutingRulesAskForEvidenceBeforeAPullRequest() throws {
        let routing = try text("context/routing.md")
        let name = try registeredTool("EVIDENCE_TOOL", in: "hooks/mod/evidence.ts")
        let line = try #require(routing.split(separator: "\n").first { $0.contains("`\(name)` tool") })
        #expect(line.contains("`\(EvidencePack.heading)`"))
        #expect(try text("hooks/mod/evidence.ts").contains("`\(EvidencePack.heading)`"))
        // An offer, never an insertion: the block goes in only when the person wants it, and a team's own template rules.
        #expect(line.contains("Offer it to the person, and add it only if they want it"))
        #expect(line.contains("attached only if the person agrees"))
        for imperative in ["put its", "in the body as it is", "Before writing"] { #expect(!line.contains(imperative), "\(imperative)") }
    }

    /// The routing rules say what the look tool gives for a failed UI test, by the name it's registered under; the hook
    /// answering it matches that name.
    @Test func theRoutingRulesNameTheLookToolForAFailedUITest() throws {
        let routing = try text("context/routing.md")
        let name = try registeredTool("LOOK_TOOL", in: "hooks/mod/look.ts")
        let line = try #require(routing.split(separator: "\n").first { $0.contains("failed UI test") })
        #expect(line.contains("`\(name)`"))
    }

    /// What the briefing and the doctor offer a worktree is a form of setup that exists.
    @Test func aWorktreeIsOfferedTheSetupThatExists() {
        #expect(Worktree.setupArguments == "\(SetupCommand().name) --worktree")
        #expect(SetupCommand().flags.contains("worktree"))
        #expect(Worktree.setupOffer(.bare).contains("`xcrew \(Worktree.setupArguments)`"))
    }

    /// The failure notes' pointer to `look` names the tool the mod registers and the CLI's command, and the result bundle's
    /// own spelling of a test in a nested suite, quoted so a shell passes the name on as it is.
    @Test func theFailureNotesPointToLookByItsNames() throws {
        let tool = try text("hooks/mod/look.ts")
        let name = try #require(tool.firstMatch(of: /export const LOOK_TOOL = \{\n  name: '(\w+)'/)?.1)
        let line = FailureNotes.lookLine(TestID(suite: "Suite", name: "test"), bundle: "/runs/Run.xcresult", cli: .bare)
        #expect(line.contains("`\(name)` tool"))
        #expect(line.contains("`xcrew \(LookCommand().name) Suite/test --bundle /runs/Run.xcresult`"))
        // The look tool's description names a nested suite's test as look's own lines do.
        #expect(tool.contains("names it, \(TestID(xcresultID: "Outer/Inner/test()").lookName).\""))
        #expect(Look.noRecording(in: "Run.xcresult", bundle: "/runs/Run.xcresult", cli: .bare).contains("`xcrew \(LookCommand().name) <Suite/test> --bundle /runs/Run.xcresult`"))
        #expect(FailureNotes.lookLine(TestID(xcresultID: "Outer/Inner/testX()"), bundle: "/b.xcresult", cli: .bare).contains("`xcrew look 'Outer/Inner/testX()' --bundle /b.xcresult`"))
        #expect(FailureNotes.lookLine(TestID(xcresultID: "Outer/Inner/sizes(value:)"), bundle: "/b.xcresult", cli: .bare).contains("`xcrew look 'Outer/Inner/sizes(value:)' --bundle /b.xcresult`"))
        #expect(FailureNotes.lookLine(TestID(suite: "Suite", name: "it's red"), bundle: "/b.xcresult", cli: .bare).contains("`xcrew look 'Suite/it'\\''s red' --bundle /b.xcresult`"))
        #expect(FailureNotes.lookLine(TestID(suite: "Suite", name: "test"), bundle: "/My App/Run.xcresult", cli: .bare).contains("`xcrew look Suite/test --bundle '/My App/Run.xcresult'`"))
    }

    /// The routing rules tell Claude how to repeat a test, with the flag the mod recognises a repeated run by, and none
    /// that stops at the first pass or failure, which can't tell flaky from real.
    @Test func theRoutingRulesRepeatATestTheWayTheModReadsIt() throws {
        let routing = try text("context/routing.md")
        #expect(routing.contains("\"-test-iterations\", \"5\", \"-test-repetition-relaunch-enabled\", \"YES\""))
        #expect(try text("hooks/mod/context.ts").contains("input.extraArgs.includes('-test-iterations')"))
        #expect(!routing.contains("-retry-tests-on-failure") && !routing.contains("-run-tests-until-failure"))
    }

    /// The second full run's note names the affected tool as the routing rules do, and both name the `-only-testing:`
    /// arguments it gives.
    @Test func theLoopNoteAndTheRoutingRulesAgreeOnTheAffectedTool() throws {
        let routing = try text("context/routing.md"), loop = try text("hooks/mod/loop.ts"), affected = try text("hooks/mod/affected.ts")
        let name = try #require(affected.firstMatch(of: /name: '([a-z-]+)'/)?.1)
        // The note names the tool by the constant; the routing rules by its name, behind ToolSearch.
        #expect(loop.contains(#"\`${AFFECTED_TOOL.name}\` tool (search for it)"#))
        #expect(routing.contains("`\(name)` tool (search for it)"))
        // The note's backticks are escaped in its template literal.
        #expect(routing.contains("`-only-testing:` arguments that run them") && loop.replacingOccurrences(of: "\\`", with: "`").contains("`-only-testing:` arguments that run them"))
    }

    /// The MobileBuildMCP launcher reads the exit statuses the CLI's `xcode --developer-dir` and the shim's `--if-built`
    /// give, and waits for the answer however long it takes.
    @Test func theLauncherReadsTheCLIsAndTheShimsStatuses() throws {
        let launcher = try text("libexec/mobilebuildmcp-server"), shim = try text("libexec/xcrew")
        #expect(launcher.contains("\"$plugin/libexec/xcrew\" --if-built xcode --developer-dir"))
        #expect(launcher.contains("\n        \(XcodeCommand.noPin)) outcome= ;;"))
        #expect(launcher.contains("\n        \(XcodeCommand.noMatch)) outcome=\"no match\" ;;"))
        #expect(shim.contains("[ -x \"$binary\" ] || exit 75") && launcher.contains("\n        75) outcome=\"not built\" ;;"))
        #expect(!launcher.contains("PIN_SECONDS") && !launcher.contains("kill") && !launcher.contains("sleep"), "the launcher keeps a time of its own")
        // Its quick look for a pin reaches as deep as the CLI's, which looks beside containers found within searchDepth.
        #expect(launcher.contains("find . -maxdepth \(ProjectLayout.searchDepth + 1) "))
    }

    /// The launcher asks the CLI for a worktree's config only where the CLI would write one: it looks for the config and
    /// xcrew's marker where `Project` keeps them, and calls setup's automatic worktree form with flags that form takes.
    @Test func theLauncherAsksSetupInWordsSetupTakes() throws {
        let launcher = try text("libexec/mobilebuildmcp-server")
        let project = Project(root: URL(fileURLWithPath: "/p"))
        func relative(_ url: URL) -> String { String(url.path.dropFirst("/p/".count)) }
        #expect(launcher.contains("[ ! -e \(relative(project.mobileBuildMCPConfig)) ]"))
        #expect(launcher.contains("\"${common%/*}/${prefix}\(relative(project.managedMarker))\""))
        let call = try #require(launcher.firstMatch(of: #/"\$plugin/libexec/xcrew" --if-built setup ([^<]+) </#)?.1)
        let flags = call.split(separator: " ").map { String($0.dropFirst(2)) }
        #expect(flags.contains("worktree") && flags.contains("auto"), "\(flags)")
        #expect(Set(flags).isSubset(of: SetupCommand.autoTakes.union(["worktree", "auto"])), "\(flags)")
    }

    /// The launcher writes its record where the doctor reads it, in the words it parses: xcrew's cache, as the shim and
    /// `Machine` name it, below `launches` at the project's real path.
    @Test func theLauncherRecordsWhatTheDoctorReads() throws {
        let launcher = try text("libexec/mobilebuildmcp-server"), shim = try text("libexec/xcrew")
        let cache = #"${XCREW_CACHE:-"$HOME/Library/Caches/xcrew"}"#
        #expect(shim.contains("cache=\(cache)\n") && launcher.contains("record=\"\(cache)/launches$(pwd -P).launch\""))
        let home = URL(fileURLWithPath: "/Users/someone")
        #expect(Machine(environment: [:], home: home, runner: SystemCommandRunner(), files: RootedFiles(roots: [home])).cacheFolder.path == "/Users/someone/Library/Caches/xcrew")

        let folder = FileManager.default.temporaryDirectory.appending(path: "xcrew-record-\(UUID().uuidString)")
        let project = Project(root: folder.appending(path: "project"))
        try FileManager.default.createDirectory(at: project.root, withIntermediateDirectories: true)
        let machine = Machine(environment: ["XCREW_CACHE": folder.appending(path: "cache").path], home: folder, runner: SystemCommandRunner(), files: RootedFiles(roots: [folder]))
        #expect(Xcodes.launchRecord(of: project, on: machine).path == folder.appending(path: "cache").path + "/launches" + project.canonicalRoot + ".launch")
        let written: [(String, Xcodes.Launch)] = [("applied $developer", .applied("/Apps/X.app/Contents/Developer")), ("no match", .noMatch), ("not built", .notBuilt), ("failed $status", .failed("1"))]
        for (outcome, launch) in written {
            #expect(launcher.contains("outcome=\"\(outcome)\""), "\(outcome)")
            let line = outcome.replacingOccurrences(of: "$developer", with: "/Apps/X.app/Contents/Developer").replacingOccurrences(of: "$status", with: "1")
            let record = Xcodes.launchRecord(of: project, on: machine)
            try FileManager.default.createDirectory(at: record.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "\(line)\n".write(to: record, atomically: true, encoding: .utf8)
            #expect(Xcodes.launch(of: project, on: machine) == launch, "\(outcome)")
        }
    }

    /// The launcher's quick look for a pin passes over the folders the project walk leaves out, hidden ones too, and
    /// reaches one level below the deepest folder that can hold a container.
    @Test func theLauncherLooksForAPinWhereTheProjectWalkDoes() throws {
        let launcher = try text("libexec/mobilebuildmcp-server")
        let look = try #require(launcher.split(separator: "\n").first { $0.contains("-name .xcode-version") }.map(String.init))
        #expect(look.contains("-maxdepth \(ProjectLayout.searchDepth + 1) "))
        #expect(look.contains("-name '.?*'"))
        for folder in ProjectLayout.dependencyFolders { #expect(look.contains("-name \(folder) "), "\(folder)") }
        #expect(look.matches(of: /-name [A-Za-z]/).count == ProjectLayout.dependencyFolders.count)
    }

    /// The routing rules say how coverage is turned on, which the changed-line note needs, and what it costs, as a fact:
    /// a project whose schemes gather coverage has it on already.
    @Test func theRoutingRulesSayHowCoverageIsTurnedOn() throws {
        let routing = try text("context/routing.md")
        #expect(routing.contains("\"-enableCodeCoverage\", \"YES\""))
        #expect(routing.contains("a scheme or test plan that gathers coverage"))
        #expect(routing.contains("Coverage slows a run"))
    }

    /// The CLI decides flaky or real; the mod reads each verdict by the names the CLI writes, and no other.
    @Test func theModKnowsEveryVerdictTheCLIGives() throws {
        let union = try #require(try text("hooks/mod/cli.ts").firstMatch(of: /verdict: ('[^}]*?')\s*\}/)?.1)
        let names = Set(union.matches(of: /'(\w+)'/).map { String($0.1) })
        #expect(names == Set([ResultBundle.Verdict.flaky, .real, .passed, .none].map(\.rawValue)))
    }

    /// The ledger words the red of a test that failed all its repeated runs as the CLI words it, so Claude reads one
    /// wording for one fact.
    @Test func theLedgerWordsAVerdictAsTheCLIDoes() throws {
        let note = try #require(ResultBundle.repetitionsNote([
            .init(test: "S/real", failed: 5, passed: 0, runs: 5, verdict: .real),
        ]))
        let ledger = try text("hooks/mod/ledger.ts")
        #expect(note.contains("S/real failed all 5 runs") && ledger.contains("`failed all ${verdict.runs} runs`"))
    }

    /// Each tool the mod defines is registered at session start and answered by a hook matching its full name.
    @Test(arguments: try! modTools.map { ($0.file, $0.constant) })
    func eachToolOfTheModsIsRegisteredAndAnswered(file: String, tool: String) throws {
        let register = try text("hooks/mod/register.ts")
        #expect(try text(file).contains("export const \(tool)_NAME = "))
        #expect(register.contains("{ tool: \(tool)_NAME }"))
        #expect(try #require(register.firstMatch(of: /for \(const tool of \[([^\]]*)\]\) await quietly\(\(\) => \$\.tool\.register\(tool\)\)/)?.1).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.contains(tool))
    }

    /// The hook answering the ledger tool matches the name Claude calls it by: `mcp__<plugin>__<name>`, from the plugin's
    /// name and the name the mod registers. A rename of either would leave every call unanswered.
    @Test func theLedgerToolsHookMatchesItsRegisteredName() throws {
        let ledger = try text("hooks/mod/ledger.ts")
        let plugin = try #require(try json(".claude-plugin/plugin.json")["name"] as? String)
        let name = try #require(ledger.firstMatch(of: /export const LEDGER_TOOL = \{\n  name: '(\w+)'/)?.1)
        #expect(ledger.contains("export const LEDGER_TOOL_NAME = 'mcp__\(plugin)__\(name)'"))
    }

    /// The plugin's MCP servers, by name, as the manifest declares them.
    func servers() throws -> [String: [String: Any]] {
        try #require(try json(".claude-plugin/plugin.json")["mcpServers"] as? [String: [String: Any]])
    }

    /// The plugin's root is this repository's, where Claude Code would read a `.mcp.json` as the project's own and find
    /// `${CLAUDE_PLUGIN_ROOT}` unset; the servers live in the manifest instead.
    @Test func theServersAreDeclaredInTheManifestNotAtTheRoot() {
        #expect(!FileManager.default.fileExists(atPath: Self.repository.appending(path: ".mcp.json").path))
    }

    @Test func marketplacePluginShipsTheThreeServers() async throws {
        let servers = try servers()
        #expect(Set(servers.keys) == ["MobileBuildMCP", "xcode", "sosumi"])

        let mobile = try #require(servers["MobileBuildMCP"])
        let arguments = try #require(mobile["args"] as? [String])
        #expect(arguments.contains("${CLAUDE_PROJECT_DIR}"), "MobileBuildMCP reads its config from its working directory")
        #expect((mobile["env"] as? [String: String])?["MOBILEBUILDMCP_SENTRY_DISABLED"] == "true")

        #expect(servers["sosumi"]?["url"] as? String == "https://sosumi.ai/mcp")
    }

    /// The hosts the manifest declares are those its servers reach by URL: no other part reaches one as xcrew ships it.
    @Test func theManifestDeclaresTheHostsItsServersReach() throws {
        let declared = try #require((try json(".claude-plugin/plugin.json")["network"] as? [String: Any])?["hosts"] as? [String])
        let reached = try servers().values.compactMap { ($0["url"] as? String).flatMap(URL.init(string:))?.host }
        #expect(declared == ["sosumi.ai"])
        #expect(Set(declared) == Set(reached))
    }

    /// The config xcrew writes leaves off what makes MobileBuildMCP download from GitHub: the project-scaffolding workflow
    /// (MobileBuildMCP 2.7.1's `manifests/workflows/project-scaffolding.yaml`), whose tools fetch templates, and
    /// incremental builds, which fetch xcodemake. Its telemetry is off in the manifest, above.
    @Test func theConfigLeavesOffWhatDownloadsFromGitHub() {
        let config = ConfigRenderer.render(.init(container: "App.xcodeproj", testSimulator: "iPhone 17", appScheme: "App", testScheme: "App"), root: URL(fileURLWithPath: "/work/App"))
        #expect(config.contains("  - simulator"))
        #expect(!config.contains("project-scaffolding"))
        #expect(!config.contains("incrementalBuildsEnabled: true"))
    }

    /// Claude Code strips a top-level field it doesn't know, and the directory flags it, so a misspelt field would do
    /// nothing in silence. These are the fields the manifest reference documents, and `network`, which
    /// `claude plugin validate` asks for by name.
    static let manifestFields: Set = [
        "$schema", "name", "displayName", "version", "description", "author", "homepage", "repository", "license", "keywords",
        "metadata", "icon", "documentationUrl", "supportUrl", "privacyPolicyUrl", "termsOfServiceUrl", "defaultEnabled",
        "engines", "dependencies", "settings", "userConfig", "types", "channels", "skills", "commands", "agents", "hooks", "mcpServers",
        "lspServers", "outputStyles", "workflows", "experimental", "network",
    ]

    @Test func marketplaceManifestUsesOnlyDocumentedFields() throws {
        let fields = Set(try json(".claude-plugin/plugin.json").keys)
        #expect(fields.subtracting(Self.manifestFields).isEmpty, "undocumented: \(fields.subtracting(Self.manifestFields).sorted())")
    }

    /// What the directory's listing shows and links to.
    @Test func listingNamesXcrewAndLinksToItsOwnPages() throws {
        let manifest = try json(".claude-plugin/plugin.json")
        #expect(manifest["displayName"] as? String == "Xcrew")
        #expect(manifest["documentationUrl"] as? String == "https://github.com/breferrari/xcrew#your-xcode-crew-inside-claude-code")
        #expect(manifest["supportUrl"] as? String == "https://github.com/breferrari/xcrew/issues")
    }

    // MARK: Anchors

    /// A heading's anchor as GitHub makes it: the words it shows (a link's text, not its URL), lowercased, with
    /// everything but letters, digits, spaces, hyphens and underscores dropped, and each space a hyphen.
    static func anchor(of heading: some StringProtocol) -> String {
        String(heading.drop { $0 == "#" }).replacing(/\[([^\]]*)\]\([^)]*\)/, with: { (link) -> String in String(link.1) })
            .trimmingCharacters(in: .whitespaces).lowercased()
            .filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" || $0 == "_" }
            .replacingOccurrences(of: " ", with: "-")
    }

    /// A Markdown file's anchors, from its headings outside code blocks.
    func anchors(in path: String) throws -> Set<String> {
        var anchors: Set<String> = []
        var inCode = false
        for line in try text(path).split(separator: "\n") {
            if line.hasPrefix("```") { inCode.toggle() }
            let level = line.prefix { $0 == "#" }.count
            guard !inCode, (1...6).contains(level), line.dropFirst(level).first == " " else { continue }
            anchors.insert(Self.anchor(of: line))
        }
        return anchors
    }

    /// GitHub's ids for headings in the README, docs and a skill, read from its rendered HTML on October 30, 2026,
    /// including bold and code markup.
    @Test(arguments: [
        ("### Your **Xcode** crew inside **Claude Code**.", "your-xcode-crew-inside-claude-code"),
        ("## Quick start", "quick-start"),
        ("### Test results Claude can act on", "test-results-claude-can-act-on"),
        ("### A guard for generated projects", "a-guard-for-generated-projects"),
        ("### Why `register.ts` holds every `$` call", "why-registerts-holds-every--call"),
        ("## SourceKit `No such module` errors", "sourcekit-no-such-module-errors"),
    ])
    func listingAnchorIsGitHubs(heading: String, id: String) {
        #expect(Self.anchor(of: heading) == id)
    }

    /// The Markdown files of the repository, which link to each other's headings.
    func markdownFiles() throws -> [String] {
        try repositoryFiles { $0.hasSuffix(".md") }
    }

    /// The repository's files that `including` takes, by path from its root, none of what's built, fetched or kept for
    /// tests to read.
    func repositoryFiles(_ including: (String) -> Bool) throws -> [String] {
        let root = Self.repository.path + "/"
        let enumerator = try #require(FileManager.default.enumerator(atPath: root))
        var files: [String] = []
        while let path = enumerator.nextObject() as? String {
            let name = URL(fileURLWithPath: path).lastPathComponent
            if [".build", ".git", "node_modules", ".claude"].contains(name) || path.hasPrefix("Tests/XcrewCoreTests/Fixtures") { enumerator.skipDescendants(); continue }
            if including(path) { files.append(path) }
        }
        return files.sorted()
    }

    /// A link to a heading, in the same file or another of the repository's, goes nowhere unless the heading is there.
    @Test func listingLinksToHeadingsLandOnOne() throws {
        let files = try markdownFiles()
        #expect(files.contains("README.md") && files.contains("docs/architecture.md"))
        var checked = 0
        for file in files {
            let folder = (file as NSString).deletingLastPathComponent
            for link in try text(file).matches(of: /\]\(([^)\s:]*)#([^)\s]+)\)/) {
                let target = link.1.isEmpty ? file : ((folder as NSString).appendingPathComponent(String(link.1)) as NSString).standardizingPath
                #expect(try anchors(in: target).contains(String(link.2)), "\(file): \(link.1)#\(link.2) names no heading")
                checked += 1
            }
        }
        #expect(checked > 0)
    }

    /// The directory's listing links to the README's top and its privacy section.
    @Test(arguments: ["documentationUrl", "privacyPolicyUrl"])
    func listingLinksLandOnREADMEHeadings(_ field: String) throws {
        let link = try #require(try json(".claude-plugin/plugin.json")[field] as? String)
        let fragment = try #require(link.firstMatch(of: /^https:\/\/github\.com\/breferrari\/xcrew#(.+)$/)).1
        #expect(try anchors(in: "README.md").contains(String(fragment)), "\(link) names no README heading")
    }

    /// The directory reads a server started as a file of the plugin with plain arguments, not through a shell's `-c`.
    @Test(arguments: [("MobileBuildMCP", "libexec/mobilebuildmcp-server", ["${CLAUDE_PROJECT_DIR}"]), ("xcode", "libexec/xcode-mcp-server", nil)])
    func marketplaceLocalServerStartsFromThePluginsScript(server: String, script: String, arguments: [String]?) throws {
        let servers = try servers()
        let entry = try #require(servers[server])
        #expect(entry["command"] as? String == "${CLAUDE_PLUGIN_ROOT}/\(script)")
        if let arguments { #expect(entry["args"] as? [String] == arguments) } else { #expect(entry["args"] == nil) }
        #expect(FileManager.default.isExecutableFile(atPath: Self.repository.appending(path: script).path))
    }

    // MARK: CI

    /// The channels the Distribution job checks, one step each, as `scripts/distribution.sh` names them.
    func distributionChannels() -> [String] {
        let script = (try? text("scripts/distribution.sh")) ?? ""
        return script.matches(of: /^  ([a-z]+)\)$/.anchorsMatchLineEndings()).map { String($0.1) }
    }

    /// Claude Code's own scan of the hooks module, from `claude plugin validate --json`, which the marketplace step writes
    /// to `XCREW_VALIDATE_REPORT`: every call on `$` it lists is one `register.ts` spells `$.noun.method(...)`, and every
    /// one it spells is listed, so a reviewer of the source reads what the mod can reach. None is listed "(via helper)",
    /// as no helper takes `$`. The report has the list only as a note's text, "register.ts calls: …", so the test reads that.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["XCREW_VALIDATE_REPORT"] != nil))
    func marketplaceScanSeesEveryCallWhereTheHooksModuleWritesIt() throws {
        let report = try Data(contentsOf: URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["XCREW_VALIDATE_REPORT"])))
        let contents = try #require((try JSONSerialization.jsonObject(with: report) as? [String: Any])?["contents"] as? [[String: Any]])
        let line = try #require(contents.flatMap { $0["notes"] as? [String] ?? [] }.first { $0.contains("register.ts calls: ") })
        let scanned = Set(line.matches(of: /\$\.(\w+\.\w+)/).map { String($0.1) })
        let source = DirectoryRule.blanked(try text("hooks/mod/register.ts"))
        let spelled = Set(source.matches(of: /\$\.(\w+)\.(\w+)\s*(?:<[^()]*>)?\(/).map { "\($0.1).\($0.2)" })
        #expect(!scanned.isEmpty)
        #expect(scanned.subtracting(spelled).isEmpty, "listed, not spelled: \(scanned.subtracting(spelled).sorted())")
        #expect(spelled.subtracting(scanned).isEmpty, "spelled, not listed: \(spelled.subtracting(scanned).sorted())")
        #expect(!line.contains("(via "), "\(line)")
    }

    /// The marketplace step hands its scan to the test above; without it, that test wouldn't run.
    @Test func marketplaceStepHandsItsScanToItsTests() throws {
        let script = try text("scripts/distribution.sh")
        #expect(script.contains("export XCREW_VALIDATE_REPORT"))
        #expect(script.contains("claude plugin validate --json . >| \"$XCREW_VALIDATE_REPORT\""))
        // And the step runs when the hooks module changes.
        let filter = try #require(try text(".github/workflows/ci.yml").firstMatch(of: /(?m)^\s*(\.claude-plugin\/\*[^\n]*)\) distribution=true/)).1
        #expect(filter.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.contains("hooks/mod/register.ts"))
    }

    /// A release is proposed only after every channel passes, as CI checks its pull request: release.sh names each.
    @Test func marketplaceReleaseChecksEveryChannel() throws {
        let call = try #require(try text("scripts/release.sh").firstMatch(of: /scripts\/distribution\.sh ([a-z ]+)/)).1
        #expect(call.split(separator: " ").map(String.init) == distributionChannels())
    }

    /// Each Distribution step runs its channel's tests by their name's prefix, so each channel has some, and every test
    /// of a file only one channel ships carries that channel's prefix.
    @Test func eachDistributionStepRunsItsChannelsTests() throws {
        let channels = distributionChannels()
        #expect(channels == ["marketplace", "listing", "techpack"])
        let source = try text("Tests/ManifestTests/ManifestTests.swift")
        let tests = source.matches(of: /func (\w+)\(/).map { String($0.1) }
        for channel in channels {
            #expect(tests.contains { $0.hasPrefix(channel) }, "no \(channel)… test for the \(channel) step")
        }
        let workflow = try text(".github/workflows/ci.yml")
        for channel in channels {
            #expect(workflow.contains("scripts/distribution.sh \(channel)"), "ci.yml has no step for \(channel)")
        }
        // A test reading the techpack's own files is the techpack step's.
        let bodies = source.split(separator: "\n    @Test").dropFirst()
        for body in bodies where body.contains("text(\"techpack.yaml\")") || body.contains("\"mcs/") {
            let name = body.firstMatch(of: /func (\w+)\(/).map { String($0.1) } ?? ""
            #expect(name == "eachDistributionStepRunsItsChannelsTests" || name.hasPrefix("techpack"), "\(name) reads the techpack's files")
        }
    }

    /// The toolchain `Package.swift` promises is the one a CI job tests: the floor job picks Xcode by the Swift version
    /// it reports, read from `swift-tools-version`, never by an Xcode name that ages.
    @Test func ciTestsTheSwiftToolsVersionFloor() throws {
        let ci = try text(".github/workflows/ci.yml")
        let floor = try #require(ci.firstMatch(of: /(?s)\n  swift-floor:\n.*?(?=\n  [a-z-]+:\n|\z)/)).output
        #expect(floor.contains("swift-tools-version"), "the floor job reads its version from Package.swift")
        #expect(floor.contains("swift --version"))
        #expect(!floor.contains(/Xcode_\d/), "an Xcode named by version")
        #expect(floor.contains("swift test"))
    }

    /// The ruleset and the release require one check, `CI`, which needs every other job: adding or renaming a job never
    /// touches them, and a job left out of `needs` fails here.
    @Test func oneCheckNeedsEveryJob() throws {
        let ci = try text(".github/workflows/ci.yml")
        let jobs = Set(try #require(ci.firstMatch(of: /(?s)\njobs:\n.*/)).output.matches(of: /(?m)^  ([a-z][a-z-]*):$/).map { String($0.1) })
        let aggregate = try #require(ci.firstMatch(of: /(?s)\n  ci:\n(.*?)(?=\n  [a-z-]+:\n|\z)/)).output.1
        #expect(aggregate.contains("name: CI\n"))
        #expect(aggregate.contains("if: always()"))
        #expect(aggregate.contains("runs-on: ubuntu-latest"))
        #expect(!aggregate.contains("checkout"), "it reads results only")
        let needs = try #require(aggregate.firstMatch(of: /needs: \[([^\]]*)\]/)).output.1
        #expect(Set(needs.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }) == jobs.subtracting(["ci"]))
        #expect(aggregate.contains(#".changes.result == "success""#), "a failed changes job must fail CI, not skip everything")
        let release = try text(".github/workflows/release.yml")
        let checks = try #require(release.firstMatch(of: /for check in ([^;]+); do/)).output.1
        #expect(checks.trimmingCharacters(in: .whitespaces) == #""CI""#)
    }

    /// CI runs on each push to main as well as on pull requests: the ruleset doesn't require a branch to be up to date
    /// with main, so two pull requests green on their own can break it together. A push has no pull request base to
    /// diff against, and its run stands in for older ones it cancels, so it runs every job.
    @Test func ciRunsEveryJobOnEachPushToMain() throws {
        let ci = try text(".github/workflows/ci.yml")
        let triggers = try #require(ci.firstMatch(of: /(?s)\non:\n(.*?)\n\n/)).output.1
        #expect(triggers.contains("  push:\n    branches: [main]\n"))
        #expect(triggers.contains("  pull_request:\n"))
        #expect(triggers.contains("  merge_group:"))
        let changes = try #require(ci.firstMatch(of: /(?s)\n  changes:\n(.*?)(?=\n  [a-z-]+:\n|\z)/)).output.1
        #expect(changes.contains("EVENT: ${{ github.event_name }}"))
        #expect(changes.contains(/if \[ "\$EVENT" = push \]; then\n\s+code=true\n\s+distribution=true\n/))
    }

    /// The CLI's release build is timed on CI's macOS runner on each push to main, and only there: those times are the
    /// basis the build's guard waits on (docs/findings.md, *Building after a reload*), and a pull request's run gains
    /// no release compile. It builds as the shim builds.
    @Test func theReleaseBuildIsTimedOnPushesToMainAsTheShimBuilds() throws {
        let ci = try text(".github/workflows/ci.yml")
        let job = try #require(ci.firstMatch(of: /(?s)\n  release-build:\n(.*?)(?=\n  [a-z-]+:\n|\z)/), "no release-build job").output.1
        #expect(job.contains("if: github.event_name == 'push'"))
        // The same runner as the Swift job, whose row it carries until it has samples of its own.
        let swift = try #require(ci.firstMatch(of: /(?s)\n  swift:\n(.*?)(?=\n  [a-z-]+:\n|\z)/)).output.1
        let runner = { (job: Substring) in job.firstMatch(of: /runs-on: (\S+)/).map { String($0.output.1) } }
        #expect(runner(job) != nil && runner(job) == runner(swift))
        #expect(job.contains("GITHUB_STEP_SUMMARY"))
        // The shim's build, its folders aside: the package is the checkout, and the scratch folder only moves `.build`.
        let shim = try #require(try text("libexec/xcrew").firstMatch(of: /swift build ([^\n]*?) --package-path/)).output.1
        let built = try #require(job.firstMatch(of: /swift build ([^\n]*)/)).output.1
        #expect(shim == built, "the shim builds with \(shim), CI with \(built)")
    }

    /// No job, step, fetch or script wait carries a time of xcrew's: a job runs to its end under GitHub's own limit, and
    /// the release script waits until it knows how things stand, which Ctrl-C ends (docs/findings.md, *No budgets*).
    @Test func noCIJobOrScriptWaitsOnATimeOfItsOwn() throws {
        for file in [".github/workflows/ci.yml", ".github/workflows/canary.yml", ".github/workflows/release.yml", "scripts/release.sh", "scripts/readme-images.sh", "scripts/registered-tools.sh", "scripts/stable-check.sh"] {
            let text = try text(file)
            for budget in ["timeout-minutes", "--max-time", "alarm ", "deadline", "86400"] {
                #expect(!text.contains(budget), "\(file) names \(budget)")
            }
        }
    }

    /// The mod type-checks on every pull request, against the API types of one Claude Code version CI names exactly, so
    /// a new release never turns a pull request red; the weekly canary type-checks it against the newest release, so
    /// drift opens an issue and the fix is a new pin (docs/findings.md, *Where the mod's API types come from*).
    @Test func theModTypeChecksAgainstAPinnedClaudeCodeAndTheCanaryAgainstTheNewest() throws {
        let ci = try text(".github/workflows/ci.yml")
        let plugin = try #require(ci.firstMatch(of: /(?s)\n  plugin:\n(.*?)(?=\n  [a-z-]+:\n|\z)/), "no plugin job").output.1
        #expect(plugin.contains(/npm install --global @anthropic-ai\/claude-code@\d+\.\d+\.\d+\n/), "the plugin job installs no exact Claude Code version")
        #expect(Self.inOrder(["npm install --global @anthropic-ai/claude-code@", "claude plugin test .", "scripts/api-types.sh", "scripts/typecheck.sh"], in: plugin), "the plugin job doesn't install, test, lay the types and type-check, in that order")
        let canary = try text(".github/workflows/canary.yml")
        #expect(Self.inOrder(["npm install --global @anthropic-ai/claude-code@latest", "scripts/api-types.sh", "scripts/typecheck.sh"], in: canary[...]), "the canary doesn't type-check against the newest Claude Code")
    }

    /// Whether each of `texts` is in `text`, each after the one before it.
    static func inOrder(_ texts: [String], in text: Substring) -> Bool {
        var rest = text[...]
        for each in texts {
            guard let found = rest.range(of: each) else { return false }
            rest = rest[found.upperBound...]
        }
        return true
    }

    /// Every job that builds Swift says which toolchain it used, so a failure on CI names the compiler that said no.
    @Test func everySwiftJobLogsItsToolchain() throws {
        for workflow in [".github/workflows/ci.yml", ".github/workflows/canary.yml"] {
            let text = try text(workflow)
            #expect(text.matches(of: /swift test/).count <= text.matches(of: /swift --version/).count, "\(workflow)")
        }
    }

    /// The README's band picture is drawn by xcrew-assets' `mockups.py`, which can't import the mod. It follows the mod's
    /// colour rule (only the ` · ` separators are faint) through one `SEP` that names the same text and theme key.
    @Test(.enabled(if: Assets.isCheckedOut, "no xcrew-assets checkout"))
    func theBandMockupDrawsTheModsColourRule() throws {
        let script = try Assets.text("mockups.py")
        let mod = try text("hooks/mod/band.ts")
        #expect(script.contains(#"SEP = (" · ", "subtle")"#))
        #expect(mod.contains("const SEPARATOR = segment(' · ', 'subtle')"))
        let band = try #require(script.firstMatch(of: /(?s)def band\(\):.*?\n\n\n/)).output
        #expect(!band.contains(#""subtle")"#), "a value drawn faint in the band mockup")
    }

    /// The running line's time and time left add up to the usual time the passing line shows beside it.
    @Test(.enabled(if: Assets.isCheckedOut, "no xcrew-assets checkout"))
    func theBandMockupsRunningLineAgreesWithItsHistory() throws {
        let band = try #require(try Assets.text("mockups.py").firstMatch(of: /(?s)def band\(\):.*?\n\n\n/)).output
        let seconds = { (clock: Substring) -> Int in
            let parts = clock.split(separator: ":").compactMap { Int($0) }
            return parts[0] * 60 + parts[1]
        }
        let elapsed = try #require(band.firstMatch(of: /"WHILE IT RUNS".*?\("(\d+:\d\d)", "text"\)/)).output.1
        let left = try #require(band.firstMatch(of: /"~(\d+:\d\d) left"/)).output.1
        let usual = try #require(band.firstMatch(of: /"WHEN IT PASSES".*?\(usual (\d+:\d\d)\)/)).output.1
        #expect(seconds(elapsed) + seconds(left) == seconds(usual), "\(elapsed) + \(left) isn't the usual \(usual)")
    }

    /// The pictures the README may show, each a file of xcrew-assets; a new one is added here and there together.
    static let pictures = ["architecture", "band", "banner", "failures-pane", "test-result"].flatMap { ["\($0).png", "\($0)-light.png"] }

    /// The xcrew-assets commit the README's images are pinned to, and every place that names it: CI checks the same
    /// commit out, so the files the README shows are the ones the tests read.
    func assetsPin() throws -> String {
        let pins = Set(try text("README.md").matches(of: /https:\/\/raw\.githubusercontent\.com\/breferrari\/xcrew-assets\/([0-9a-f]+)\//).map { String($0.1) })
        #expect(pins.count == 1, "the README names \(pins.count) commits of xcrew-assets: \(pins.sorted())")
        let pin = try #require(pins.first)
        #expect(pin.count == 40, "\(pin) isn't a full commit")
        return pin
    }

    @Test func listingPicturesArePinnedWhereCIChecksThemOut() throws {
        let pin = try assetsPin()
        // Every Swift test run reads them: CI's three jobs and the weekly canary's.
        let workflows = [try text(".github/workflows/ci.yml"), try text(".github/workflows/canary.yml")]
        let checkouts = workflows.flatMap { $0.matches(of: /repository: breferrari\/xcrew-assets\n\s+ref: ([0-9a-f]+) # (v[\d.]+)/) }
        #expect(checkouts.count == 4, "the workflows check xcrew-assets out in \(checkouts.count) jobs")
        #expect(checkouts.allSatisfy { String($0.1) == pin }, "a workflow checks out another commit than the README's \(pin)")
        #expect(workflows[1].contains("XCREW_ASSETS: ${{ github.workspace }}/xcrew-assets"), "the canary's Swift tests don't read the checkout")
        #expect(!FileManager.default.fileExists(atPath: Self.repository.appending(path: "assets").path), "assets/ is back in the repository")
    }

    /// Each pinned picture is a file of xcrew-assets.
    @Test(.enabled(if: Assets.isCheckedOut, "no xcrew-assets checkout"))
    func listingPicturesAreFilesOfTheAssets() {
        for picture in Self.pictures {
            #expect(FileManager.default.fileExists(atPath: Assets.root.appending(path: picture).path), "xcrew-assets has no \(picture)")
        }
    }

    /// The plugin's icon, which the directory's listing shows, is xcrew-assets' `icon.png` at the pinned commit, byte for
    /// byte: it's drawn and rendered there.
    @Test(.enabled(if: Assets.isCheckedOut, "no xcrew-assets checkout"))
    func listingIconIsTheAssetsIcon() throws {
        let shipped = try Data(contentsOf: Self.repository.appending(path: ".claude-plugin/icon.png"))
        #expect(shipped == (try Data(contentsOf: Assets.root.appending(path: "icon.png"))), ".claude-plugin/icon.png isn't xcrew-assets' icon.png")
    }

    /// CI runs the assets' tests or fails: a missing checkout there is a broken workflow, not a Mac without the clone.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CI"] == "true"))
    func listingCIHasTheAssets() {
        #expect(Assets.isCheckedOut, "XCREW_ASSETS names no xcrew-assets checkout: \(Assets.root.path)")
    }

    /// Each README picture shows in the reader's theme: a `<picture>` whose light and dark sources and dark fallback are
    /// xcrew-assets files at the pinned commit, by absolute URL, since the plugin directory's listing shows the README
    /// away from the repository. The light file is the dark one's `-light` twin from `mockups.py --light`.
    @Test func listingPicturesFollowTheReadersTheme() throws {
        let readme = try text("README.md")
        let raw = "https://raw.githubusercontent.com/breferrari/xcrew-assets/\(try assetsPin())/"
        let pictures = readme.matches(of: /(?s)<picture>(.*?)<\/picture>/).map { String($0.1) }
        #expect(pictures.count == 5)
        for picture in pictures {
            let light = try #require(picture.firstMatch(of: /media="\(prefers-color-scheme: light\)" srcset="([^"]+)"/)).output.1
            let dark = try #require(picture.firstMatch(of: /media="\(prefers-color-scheme: dark\)" srcset="([^"]+)"/)).output.1
            let fallback = try #require(picture.firstMatch(of: /<img src="([^"]+)" alt="[^"]+"/)).output.1
            #expect(fallback == dark, "\(fallback) isn't the dark source")
            #expect(light == dark.replacingOccurrences(of: ".png", with: "-light.png"), "\(light) isn't \(dark)'s light twin")
            for source in [light, dark] {
                #expect(source.hasPrefix(raw), "\(source) isn't an xcrew-assets file at the pinned commit")
                #expect(Self.pictures.contains(String(source.dropFirst(raw.count))), "\(source) isn't one of the pictures")
            }
        }
        // Outside the pictures, only the badges are images.
        let others = readme.replacing(/(?s)<picture>.*?<\/picture>/, with: "").matches(of: /!\[[^\]]*\]\(([^)\s]+)/).map { String($0.1) }
        #expect(others.allSatisfy { $0.hasPrefix("https://img.shields.io/") }, "\(others)")
    }

    /// A README section: from its heading to the next heading at its level or above.
    func readmeSection(_ heading: String) throws -> Substring {
        let readme = try text("README.md")
        let start = try #require(readme.range(of: "\n\(heading)\n")).upperBound
        let level = heading.prefix { $0 == "#" }.count
        let end = readme[start...].ranges(of: "\n#").map(\.upperBound).first { hash in
            let hashes = readme[hash...].prefix { $0 == "#" }.count + 1
            return hashes <= level && readme[readme.index(hash, offsetBy: hashes - 1)...].first == " "
        }
        return readme[start..<(end ?? readme.endIndex)]
    }

    /// A row of a table in the README's Privacy section, under the part that names who does it (`**The mod**`, `**The CLI**`).
    func privacyRow(_ row: String, of part: String) throws -> String {
        let privacy = try readmeSection("### Privacy")
        let after = try #require(privacy.range(of: "**\(part)**")).upperBound
        let rows = privacy[after...].matches(of: /\n\| \*\*([^*]+)\*\* \| ([^\n]+)/)
        return try #require(rows.first { $0.1 == row }.map { String($0.2) }, "no \(row) row under \(part)")
    }

    /// Privacy names every program the CLI starts: each one its source runs by name, other than `CLI.run`, which runs one
    /// of the CLI's own commands.
    @Test func listingPrivacyNamesEveryProgramTheCLIStarts() throws {
        let sources = try FileManager.default.subpathsOfDirectory(atPath: Self.repository.appending(path: "Sources").path).filter { $0.hasSuffix(".swift") }
        let programs = try Set(sources.flatMap { file in
            try text("Sources/\(file)").matches(of: /(\w+)\.run\(\[?"([\w.-]+)"/).filter { $0.1 != "CLI" }.map { String($0.2) }
        })
        #expect(programs.isSuperset(of: ["xcrun", "git"]))
        // The doctor reaches no network: nothing the CLI starts sends anything.
        #expect(!programs.contains("curl"))
        let starts = try privacyRow("Starts", of: "The CLI")
        for program in programs {
            #expect(starts.contains("`\(program)"), "Privacy doesn't say why the CLI starts \(program)")
        }
    }

    /// Privacy names every event the mod hooks.
    @Test func listingPrivacyNamesEveryEventTheModHooks() throws {
        let events = Set(try text("hooks/mod/register.ts").matches(of: /on\('([a-z.]+)'/).map { String($0.1) })
        #expect(events.contains("tool.call"))
        let hooks = try privacyRow("Hooks", of: "The mod")
        for event in events {
            #expect(hooks.contains("`\(event)`"), "Privacy doesn't say what the mod's \(event) hook does")
        }
    }

    /// What Privacy says of each value the mod keeps: in Claude Code's store across sessions, by its key's prefix, and in
    /// the session's state, by its atom's key.
    static let keptValues = [
        "durations": "each build, test and run's recent durations, by the repository it ran in",
        "failed": "the failed runs' durations kept apart",
        "updated": "when each last ran",
        "tests": "how many tests each test run ran",
        "xcode": "the build of the Xcode it last ran with",
        "logs": "whether its server writes a log to follow",
        "ledger": "red-to-green ledger of tests",
        "run": "the run in progress",
        "elsewhere": "the runs going in the project's other worktrees",
        "loop": "how many whole-suite runs each scope has had",
        "failures": "the last failing run's failures",
        "problems": "the doctor's latest problems",
        "build": "which build of the CLI to run",
        "row": "each build or test result's row",
        "stale": "the generate command a manifest edit is waiting on",
        "setup": "whether a build or test has looked for a scheme to build with",
        "form": "the setup form's choices and picks",
        "wroteConfig": "whether Claude has yet to be told the form wrote a config",
    ]

    /// Privacy names every value the mod keeps: each atom's key, written in the atom or in the const it takes.
    @Test func listingPrivacyNamesEveryValueTheModKeeps() throws {
        let register = try text("hooks/mod/register.ts")
        let consts = Dictionary(uniqueKeysWithValues: register.matches(of: /const (\w+) = \{ plugin: 'xcrew', key: '(\w+)' \}/).map { (String($0.1), String($0.2)) })
        let atoms = register.matches(of: /[^\w.]atom\((?:\{ plugin: 'xcrew', key: '(\w+)' \}(?: as const)?|(\w+)),/).compactMap { call in
            call.1.map(String.init) ?? call.2.flatMap { consts[String($0)] }
        }
        let modules = try ["timing", "ledger"].map { try text("hooks/mod/\($0).ts") }.joined()
        let prefixes = modules.matches(of: /`(\w+)\.\$\{|_PREFIX = '(\w+)\.'/).map { String($0.1 ?? $0.2 ?? "") }
        #expect(atoms.contains("stale") && prefixes.contains("ledger"))
        #expect(Set(atoms + prefixes) == Set(Self.keptValues.keys))
        let reads = try privacyRow("Reads", of: "The mod")
        for (key, said) in Self.keptValues {
            #expect(reads.contains(said), "Privacy doesn't say the mod keeps \(key): \(said)")
        }
    }

    /// The README's doctor report lists the doctor's checks, in the order the doctor prints them.
    @Test func listingDoctorReportListsEveryCheck() throws {
        let report = try #require(try text("README.md").firstMatch(of: /(?s)```\n(ok    mobilebuildmcp\/version.*?)```/)).1
        let listed = report.split(separator: "\n").compactMap { $0.split(separator: " ", omittingEmptySubsequences: true).dropFirst().first.map(String.init) }
        #expect(listed == Doctor.checks.map(\.id))
    }

    /// The README names each of the CLI's commands in what it says of how Xcrew works.
    @Test func listingHowItWorksNamesEveryCommand() throws {
        let table = try readmeSection("## How it works")
        for command in CLI.commands {
            #expect(table.contains("`\(command.name)`") || table.contains("`xcrew \(command.name)"), "How it works doesn't name \(command.name)")
        }
    }

    /// Nothing in the README or the contributing guide pipes a download into a shell.
    @Test(arguments: ["README.md", "CONTRIBUTING.md"])
    func listingRunsNoDownload(_ file: String) throws {
        #expect(try text(file).firstMatch(of: /(curl|wget)[^\n|]*\|\s*(sudo\s+)?(ba|z)?sh\b/) == nil)
    }

    @Test func everyFlagACommandReadsIsDeclared() throws {
        for command in CLI.commands {
            let file = "Sources/XcrewCLI/\(String(describing: type(of: command))).swift"
            let read = try text(file).matches(of: /arguments\.has\("([\w-]+)"\)/).map { String($0.1) }
            #expect(Set(read).isSubset(of: command.flags), "\(file) reads \(Set(read).subtracting(command.flags).sorted())")
        }
    }

    /// The briefing keeps Claude off DerivedData, and its line on `xcodebuild` and `simctl` names only simulator tools
    /// the setup's config enables, so it never points at a tool that isn't there.
    @Test func routingKeepsClaudeOffDerivedDataAndOnTheEnabledTools() throws {
        let routing = try text("context/routing.md")
        #expect(routing.contains("- **DerivedData:** never delete it unless the person asks."))
        let bash = try #require(routing.split(separator: "\n").first { $0.hasPrefix("- **`xcodebuild`, `simctl` and the `mobilebuildmcp` CLI through Bash:**") })
        let named = Set(bash.matches(of: /`([a-z]+_[a-z_]+)`/).map { String($0.1) })
        #expect(!named.isEmpty)
        #expect(named.isSubset(of: Set(ConfigRenderer.simEnvTools)), "\(named.subtracting(ConfigRenderer.simEnvTools).sorted())")
    }

    /// The setup skill checks every simulator it would pass before setup writes it, and offers the exact create command.
    @Test func setupSkillChecksSimulatorsBeforePassingThem() throws {
        let step = try #require(try text("skills/setup/SKILL.md").split(separator: "\n").first { $0.contains("**Simulators:**") })
        #expect(step.contains("`list_sims`"))
        #expect(step.contains("`xcrun simctl create"))
        #expect(step.contains("Pass only simulators that exist to setup"))
    }

    /// The doctor flags a config that reaches the `xcode-ide` bridge by every bridge tool name the mod reads.
    @Test func theDoctorFlagsEveryBridgeToolTheModReads() throws {
        let named = Set(try text("hooks/mod/tools.ts").matches(of: /xcode_(?:ide|tools)_\w*/).map { String($0.0) })
        #expect(!named.isEmpty)
        for name in named {
            #expect(ConfigRenderer.reachesXcodeIDE(["customWorkflows.mine": [name.hasSuffix("_") ? name + "XcodeWrite" : name]]), "\(name)")
        }
    }

    /// The reference skill names the tool groups setup enables, so Claude isn't sent to one that's off.
    @Test func referenceSkillNamesTheEnabledToolGroups() throws {
        let line = try #require(try text("skills/reference/SKILL.md").split(separator: "\n").first { $0.hasPrefix("- Enabled tool groups:") })
        let named = line.prefix { $0 != "." }.matches(of: /`([a-z-]+)`/).map { String($0.1) }
        #expect(named == ConfigRenderer.workflows)
    }

    /// Every run of the Swift tests in CI (both Swift jobs, and the canary's) checks the test bed out, at one commit,
    /// named in full: a tag can move, and there a missing checkout fails `ciHasTheTestBed`. The canary's saved-result
    /// and background checks read it too.
    @Test func everySwiftTestRunPinsTheSameTestBed() throws {
        let workflows = [try text(".github/workflows/ci.yml"), try text(".github/workflows/canary.yml")]
        let pins = workflows.flatMap { $0.matches(of: /repository: breferrari\/xcrew-testbed\n\s+ref: ([0-9a-f]+)/).map { String($0.1) } }
        #expect(pins.count == 3)
        #expect(Set(pins).count == 1)
        #expect(pins.allSatisfy { $0.count == 40 })
        let runs = workflows.map { $0.components(separatedBy: "XCREW_TESTBED: ${{ github.workspace }}/xcrew-testbed").count - 1 }
        #expect(runs == [2, 3])
    }

    /// The canary opens an issue only on main, the schedule's or a dispatch there: a dispatch on a branch tests the canary
    /// itself, and its failure is that branch's to fix. It opens one for a failed run, and for a scheduled run that ended
    /// cancelled: nobody cancels a scheduled run by hand, and the workflow has no concurrency group to supersede one, so it
    /// hung until GitHub's job limit, which ends a job cancelled, not failed (docs/findings.md, *Where the mod's API types
    /// come from*). `scripts/canary-issue.sh`, told how the job ended, opens the issue.
    @Test func theCanaryOpensAnIssueOnMainForAFailedOrHungRun() throws {
        let canary = try text(".github/workflows/canary.yml")
        let step = try #require(canary.firstMatch(of: /(?s)- name: Open an issue when something broke\n\s+if: ([^\n]+)\n(.*)/)).output
        #expect(step.1 == "(failure() || (cancelled() && github.event_name == 'schedule')) && github.ref == 'refs/heads/main'")
        #expect(step.2.contains("${{ job.status }}"), "the step doesn't say how the job ended")
        #expect(step.2.contains("scripts/canary-issue.sh"))
        #expect(canary.firstMatch(of: /(?m)^\s*concurrency:/) == nil, "a concurrency group can cancel a scheduled run that didn't hang")
    }

    /// Only the weekly canary can tell a `stable` still settling after a release from one left behind, and only the
    /// newest Claude Code can say xcrew still reads its saved-result notice, a backgrounded call's handle and
    /// notification, and a closed MCP connection's error, whose wordings aren't documented, and still updates a plugin
    /// that follows a branch by its version, and only the newest MobileBuildMCP can say it still registers every tool
    /// the config xcrew writes asks for.
    @Test(arguments: ["scripts/stable-check.sh ", "scripts/saved-notice.sh ", "scripts/background-texts.sh ", "scripts/closed-connection.sh ", "scripts/stable-follows.sh ", "scripts/registered-tools.sh "])
    func theCanaryRunsEachUpstreamCheck(_ script: String) throws {
        #expect(try text(".github/workflows/canary.yml").contains(script))
    }

    /// The canary fails on the same `xcode-ide` bridge tools the doctor flags in a config.
    @Test func theCanaryAndTheDoctorNameTheSameBridgeTools() throws {
        let pattern = try #require(try text("scripts/registered-tools.sh").firstMatch(of: /grep -E '(\^xcode_[^']+)'/)).1
        let canary = try Regex(String(pattern))
        for name in ["xcode_ide_call_tool", "xcode_ide_list_tools", "xcode_tools_bridge_status", "xcode_tools_XcodeWrite", "session_show_defaults", "build_sim"] {
            #expect((name.firstMatch(of: canary) != nil) == ConfigRenderer.reachesXcodeIDE(["enabledWorkflows": [name]]), "\(name)")
        }
    }

    /// The shim's cleanup tells a build by its folder's name, the key it hashes to: the pattern names as many hex
    /// characters as the key keeps, or a build would never match and none would go.
    @Test func theShimsCleanupMatchesTheKeysLength() throws {
        let shim = try text("libexec/xcrew")
        let kept = try #require(shim.firstMatch(of: /\| shasum \| cut -c1-(\d+)\)/)?.1, "libexec/xcrew no longer cuts its key from shasum")
        let pattern = try #require(shim.firstMatch(of: /(?m)^ *keyform="([^"]*)"$/)?.1, "libexec/xcrew names no build pattern")
        #expect(pattern.matches(of: /\$hex/).count == Int(kept), "the build pattern names \(pattern.matches(of: /\$hex/).count) characters, the key keeps \(kept)")
    }

    /// The mod gives no CLI call a time: none names one, by a constant or at the call, and each runs to its end
    /// (docs/findings.md, *No budgets*).
    @Test func theModGivesNoCallATime() throws {
        let register = try text("hooks/mod/register.ts"), cli = try text("hooks/mod/cli.ts")
        for name in ["XCREW_WITHIN_MS", "timeoutMs", "ON_RESULT_MS", "ASKED_MS", "UNWAITED_MS", "OutOfTime", "StillBuilding"] {
            #expect(!register.contains(name) && !cli.contains(name), "the mod names \(name)")
        }
        let numbered = register.matches(of: /(?:answer|xcrew)\(\$, [^\n]*?, (\d[\d_]*)(?:\)|, )/).map { String($0.output.0) }
        #expect(numbered.isEmpty, "calls with a time written at the call: \(numbered)")
    }

    /// What xcrew records about a project's work is kept as long as Claude Code keeps sessions: the mod reads
    /// `cleanupPeriodDays`, defaults to the CLI's own fallback, and passes the CLI the variable it reads.
    @Test func recordsAreKeptForClaudeCodesSessionAge() throws {
        let timing = try text("hooks/mod/timing.ts")
        let fallback = try #require(timing.firstMatch(of: /KEPT_DAYS_DEFAULT = (\d+)/)?.1, "timing.ts no longer names KEPT_DAYS_DEFAULT")
        #expect(Int(fallback) == KeptDays.fallback)
        #expect(KeptDays.fallback == 30, "cleanupPeriodDays' documented default")
        let register = try text("hooks/mod/register.ts")
        #expect(register.contains("key: 'cleanupPeriodDays'"))
        #expect(register.contains("\(KeptDays.variable): "), "the mod's spawn doesn't pass \(KeptDays.variable)")
    }

    /// `xcrew space` says which builds the launcher keeps, by rule and not by age: the launcher dates nothing.
    @Test func spaceSaysWhichBuildsTheLauncherKeeps() throws {
        #expect(!(try text("libexec/xcrew").contains("-mtime")))
        #expect(try text("Sources/XcrewCore/Storage/Space.swift").contains("removes a build no checkout uses"))
    }

    /// The launcher drops a checkout's stamp by the CLI's own rule for a gone folder: its `is_gone`, run on the same
    /// folders, finds the ones `xcrew gone` finds, a refused folder, a missing one above, and an unmounted volume included.
    @Test func theLauncherFindsACheckoutGoneAsTheCLIDoes() async throws {
        let shim = try text("libexec/xcrew")
        let functions = try ["missing", "is_gone"].map { name in
            let start = try #require(shim.range(of: "\n\(name)() {\n"))
            let end = try #require(shim.range(of: "\n}\n", range: start.upperBound..<shim.endIndex))
            return String(shim[start.lowerBound..<end.upperBound])
        }
        let base = FileManager.default.temporaryDirectory.appending(path: "xcrew-gone-\(UUID().uuidString)")
        let locked = base.appending(path: "locked")
        try FileManager.default.createDirectory(at: base.appending(path: "there"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: base)
        }
        let files = LocalFiles()
        let volumes = files.mountedVolumes()
        let unmounted = "/Volumes/xcrew-unmounted-\(UUID().uuidString)"
        let mounted = volumes.filter { $0.hasPrefix("/Volumes/") }.sorted().prefix(1).map { "\($0)/xcrew-missing-\(UUID().uuidString)" }
        let folders = ["there", "gone", "missing/App", "locked/App"].map { base.appending(path: $0).path } + [unmounted, unmounted + "/App", "relative/App"] + mounted
        let script = functions.joined() + #"for folder in "$@"; do is_gone "$folder" && printf '%s\n' "$folder"; done; exit 0"#
        let launcher = await SystemCommandRunner().run(["/bin/sh", "-c", script, "sh"] + folders, stdin: nil)
        let cli = GoneFolders.gone(folders, mounted: volumes, files: files)
        #expect(launcher.stdout.split(separator: "\n").map(String.init) == cli)
        #expect(cli.contains(base.appending(path: "gone").path))
    }

    /// `worktree prune` finds the launcher's stamps as the launcher does: its own `find` over the same tree names the
    /// same checkouts, an in-progress stamp and a folder named like a stamp included.
    @Test func pruneFindsTheLaunchersStampsAsTheLauncherDoes() async throws {
        let shim = try text("libexec/xcrew")
        let filter = "-type f -name '*.key' ! -name '*.key.[0-9]*.key'"
        #expect(shim.contains("find \"$cache/roots\" \(filter) 2>/dev/null | while"))
        let cache = FileManager.default.temporaryDirectory.appending(path: "xcrew-stamps-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cache) }
        for path in ["work/App.key", "work/App.key.4242.key", "work/api.key/App.key", "work/B.key.7x.key", "work/notes.txt"] {
            let file = cache.appending(path: "roots/" + path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "k\n".write(to: file, atomically: true, encoding: .utf8)
        }
        let roots = cache.appending(path: "roots").resolvingSymlinksInPath().path
        let found = await SystemCommandRunner().run(["/bin/sh", "-c", "find \"$1\" \(filter)", "sh", roots], stdin: nil)
        let launcher = found.stdout.split(separator: "\n").map { String($0.dropFirst(roots.count).dropLast(".key".count)) }.sorted()
        #expect(launcher == ["/work/App", "/work/api.key/App"])
        #expect(LauncherStamps.all(in: cache).keys.sorted() == launcher)
    }

    /// Every field `xcrew evidence` reads from the mod's ledger is one the ledger's types declare: a field renamed on one
    /// side would make the command refuse the mod's JSON.
    @Test func theEvidenceInputReadsTheLedgersFields() throws {
        let json = #"{"ledger":[{"test":"T","red":{"scope":"s","at":1,"message":"m","bundle":"b"},"green":{"scope":"s","at":2},"flaky":{"failed":1,"runs":2}}],"times":[]}"#
        let entry = try #require(try JSONDecoder().decode(EvidenceInput.self, from: Data(json.utf8)).ledger.first)
        let labels = { (value: Any) in Mirror(reflecting: value).children.compactMap(\.label) }
        let declared = try #require(try text("hooks/mod/ledger.ts").firstMatch(of: /export type LedgerRun = \{([^}]*)\}[\s\S]*?export type LedgerEntry = (.*)/))
        let flakiness = try #require(try text("hooks/mod/ledger.ts").firstMatch(of: /export type Flakiness = (.*)/)?.1)
        let types = String(declared.1) + String(declared.2) + String(flakiness)
        for field in labels(entry) + labels(entry.red) + labels(try #require(entry.flaky)) {
            #expect(types.contains("\(field):") || types.contains("\(field)?:"), "ledger.ts doesn't declare `\(field)`")
        }
    }

    /// The routing rules guard a failed snapshot test's reference, on the line naming the word its notes list images
    /// with: it's re-recorded only with the person's agreement.
    @Test func theRoutingRulesGuardASnapshotsReference() throws {
        let routing = try text("context/routing.md")
        let rule = try #require(routing.components(separatedBy: "\n").first { $0.contains("`\(FailureNotes.imageLabel)`") })
        #expect(rule.contains("Re-record a reference only when the person agrees"))
    }

    /// The mod writes the card in the format the CLI reads: its version and its fields.
    @Test func theCardsFormatIsTheCLIs() throws {
        let card = try text("hooks/mod/card.ts")
        let version = try #require(card.firstMatch(of: /CARD_VERSION = (\d+)/)?.1)
        #expect(Int(version) == ProjectCard.version)
        let type = try #require(card.firstMatch(of: /export type SavedCard = \{([^}]*)\}/)?.1)
        let fields = Set(type.matches(of: /(\w+)\??:/).map { String($0.1) })
        let entry = ProjectCard.Entry(folder: "", branch: "", updated: 0, text: nil)
        #expect(fields == Set(Mirror(reflecting: entry).children.compactMap(\.label)))
    }

    /// The card is filed under the branch as the mod's ledger names it: the branch, else `commit <sha>`.
    @Test func theCardsBranchIsTheLedgers() throws {
        let label = try #require(try text("hooks/mod/ledger.ts").firstMatch(of: /(?s)export function label\(head: Head, isShort: boolean\): string \{(.*?)\n\}/)?.1)
        #expect(label.contains("if (head.branch) return head.branch"))
        #expect(label.contains("if (head.commit) return `commit ${isShort ? head.commit.slice(0, 12) : head.commit}`"))
        #expect(ProjectCard.branchKey(.branch("main")) == "main")
        #expect(ProjectCard.branchKey(.commit("0123456789abcdef0123")) == "commit 0123456789abcdef0123")
    }

    /// On a Team plan Claude Code's own security plugin seats itself outermost and passes over a user plugin's prompt
    /// hooks (prompt.context, prompt.section, prompt.attachment) and its classic.* ones, so the mod registers none: the
    /// card reaches Claude through the session-start hook (docs/findings.md, *Prompt hooks a plugin can't count on*).
    @Test func theModRegistersNoPromptOrClassicHook() throws {
        let register = try text("hooks/mod/register.ts")
        let events = register.matches(of: /on\('([\w.]+)'/).map { String($0.1) }
        #expect(!events.isEmpty)
        #expect(events.filter { ["prompt.context", "prompt.section", "prompt.attachment"].contains($0) || $0.hasPrefix("classic.") } == [])
    }

    /// The band puts the doctor's restart warnings first and keeps them until done, by those checks' ids.
    @Test func theModKnowsTheRestartChecks() throws {
        let problems = try text("hooks/mod/problems.ts")
        #expect(problems.contains("export const RESTART_CHECK = '\(ConfigLoadedCheck().id)'"))
        #expect(problems.contains("export const BRIEFING_CHECK = '\(BriefingCurrentCheck().id)'"))
    }

    /// The setup skill takes the container from `xcrew project --setup` instead of searching, by the answer's own keys.
    @Test func theSetupSkillAsksTheCLI() throws {
        let skill = try text("skills/setup/SKILL.md")
        let answer = ProjectCommand.Answer(isGenerated: false, container: "A.xcworkspace", containerProblem: "why")
        let keys = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(answer)) as? [String: Any]).keys
        #expect(skill.contains("`\(Self.launcher) project --setup`"))
        for key in keys where key != "isGenerated" {
            #expect(skill.contains("`\(key)`"), "the skill doesn't name `\(key)`")
        }
    }

    /// The setup skill hands Claude a command line; an option `xcrew setup` doesn't declare would be refused.
    @Test func theSetupSkillPassesOnlyOptionsSetupDeclares() throws {
        let line = try #require(try text("skills/setup/SKILL.md").firstMatch(of: /`"\$\{CLAUDE_PLUGIN_ROOT\}\/libexec\/xcrew" setup [^`]*`/)?.0)
        let options = Set(line.matches(of: /--([\w-]+)/).map { String($0.1) })
        #expect(!options.isEmpty)
        #expect(options.isSubset(of: SetupCommand().valuedOptions.union(SetupCommand().flags)), "\(options.subtracting(SetupCommand().valuedOptions).sorted())")
    }

    /// The options setup takes that no mcs prompt answers are the person's to opt into, so the skill's confirming step
    /// offers each: named only where it runs setup, Claude never brought them up.
    @Test func theSetupSkillOffersEveryOptInWhereThePersonConfirms() throws {
        let step = try #require(try text("skills/setup/SKILL.md").split(separator: "\n").first { $0.hasPrefix("2. ") })
        let optIns = SetupCommand().valuedOptions.subtracting(SetupCommand.mcsKeys.keys)
        #expect(!optIns.isEmpty)
        for option in optIns { #expect(step.contains("`--\(option)"), "step 2 doesn't offer --\(option)") }
    }

    /// The setup form builds `xcrew setup`'s options from its picks; one setup doesn't declare would be refused.
    @Test func theSetupFormPassesOnlyOptionsSetupDeclares() throws {
        let form = try text("hooks/mod/form.ts")
        let options = Set(form.matches(of: /(?:option|choice)\('([\w-]+)'/).map { String($0.1) } + form.matches(of: /'--([\w-]+)'/).map { String($0.1) })
        #expect(options.count >= 10, "found too few options; the pattern no longer matches how the form builds them")
        #expect(options.isSubset(of: SetupCommand().valuedOptions.union(SetupCommand().flags)), "\(options.subtracting(SetupCommand().valuedOptions.union(SetupCommand().flags)).sorted())")
    }

    /// The form reads `xcrew setup --choices`' JSON by the keys `types/index.d.ts` names: a key either side renames would
    /// quietly empty the form.
    @Test func theFormsChoicesTypeNamesTheCLIsKeys() throws {
        let types = try text("types/index.d.ts")
        let block = try #require(types.firstMatch(of: /export type SetupChoices = \{[\s\S]*?\n\}/)?.0)
        var choices = SetupChoices()
        choices.container = "A"; choices.containerProblem = "p"; choices.worktree = true
        choices.schemes = [.init(name: "S", container: "A", roles: [.app, .unitTests, .uiTests], app: "App", unitTestTargets: 2, uiTestTargets: 1)]
        choices.simulators = [.init(name: "iPhone", runtime: "27.2", twoDisplays: true)]
        choices.picks = .init(appScheme: "S", uiScheme: "S", testScheme: "S", bundleID: "b", testSimulator: "iPhone", appSimulator: "iPhone")
        choices.config = .init(owner: .edited, scheme: "S", debuggerBackend: "dap")
        choices.finishedTestBundles = .drop
        let json = String(decoding: try JSONEncoder().encode(choices), as: UTF8.self)
        let keys = Set(json.matches(of: /"(\w+)":/).map { String($0.1) })
        for key in keys { #expect(block.contains("\(key)"), "types/index.d.ts' SetupChoices doesn't name \(key)") }
        for value in ["app", "unit-tests", "ui-tests", "xcrew", "edited", "other", "keep", "drop"] { #expect(block.contains("'\(value)'"), "\(value)") }
        // What the form passes back as --finished-test-bundles is what setup takes.
        for value in ["keep", "drop"] { #expect(FinishedTestBundlesChoice(rawValue: value) != nil, "\(value)") }
    }

    /// The setup form tells Claude what setup printed by the lines' starts: the `session_set_defaults` calls and the
    /// restart line. Each start the mod reads is what setup prints.
    @Test func theFormReadsSetupsCallsAndRestartLineByTheirStarts() throws {
        let form = try text("hooks/mod/form.ts")
        let call = try #require(form.firstMatch(of: /export const CALL_START = '([^']*)'/)?.1, "form.ts names no CALL_START")
        let restart = try #require(form.firstMatch(of: /export const RESTART_START = '([^']*)'/)?.1, "form.ts names no RESTART_START")
        #expect(try #require(LiveDefaults.call(["scheme": "App"])).hasPrefix(String(call)))
        #expect(SetupCommand.restartLine.hasPrefix(String(restart)))
        let reader = try #require(form.firstMatch(of: /export function setupFact[\s\S]*?\n}/)?.0, "form.ts has no setupFact")
        #expect(reader.contains("CALL_START") && reader.contains("RESTART_START"), "setupFact no longer reads the lines by these starts")
    }

    /// The form tells a write by the line setup prints when it wrote the config.
    @Test func theFormKnowsSetupsWroteLine() throws {
        let line = try #require(try text("hooks/mod/form.ts").firstMatch(of: /export const WROTE = '([^']*)'/)?.1)
        #expect(try text("Sources/XcrewCLI/SetupCommand.swift").contains("xcrew: \(line)"))
    }

    /// The offer to set up names the form for the person, and `/xcrew`'s usage lists it, as the mod answers it.
    @Test func theSetupOfferAndTheUsageNameTheForm() throws {
        #expect(SessionBriefing.setupOffer.contains("`/xcrew setup`"))
        #expect(try text("hooks/mod/command.ts").contains("'/xcrew setup "))
        #expect(try text("hooks/mod/register.ts").contains("subcommand === 'setup'"))
    }

    /// The mod runs the CLI with options of its own; one a command doesn't declare would be refused, and the mod
    /// would quietly lose that answer.
    @Test func everyOptionTheModPassesIsDeclared() throws {
        let folder = Self.repository.appending(path: "hooks/mod")
        let sources = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".ts") && !$0.hasSuffix(".test.ts") }
        var calls = 0
        for source in sources {
            for line in try text("hooks/mod/\(source)").components(separatedBy: "\n") {
                let named = [line.firstMatch(of: /\[\s*'([\w-]+)'/)?.1, line.firstMatch(of: /\.\.\.([a-z]+)Args\(/)?.1].compactMap { $0.map(String.init) }
                guard let command = CLI.commands.first(where: { named.contains($0.name) }) else { continue }
                let name = command.name
                calls += 1
                for option in line.matches(of: /'--([\w-]+)'/).map({ String($0.1) }) {
                    #expect(command.valuedOptions.contains(option) || command.flags.contains(option), "\(source): xcrew \(name) --\(option)")
                }
            }
        }
        #expect(calls >= 4, "found no CLI calls in the mod; the pattern no longer matches how it builds them")
    }

    // MARK: The machine

    /// The time is read through `Machine` alone, as everything else that touches the machine is, so a test gives the CLI
    /// a time of its own: no other source reads the wall clock (`Date()`, `Date.init()`, `NSDate()`, `Date.now`, a bare
    /// `.now`, `timeIntervalSinceNow`, `CFAbsoluteTimeGetCurrent`, `systemUptime`, `DispatchWallTime`). A deadline
    /// measures a wait, not the time, and stays when it names its clock, `ContinuousClock.now`. The pattern checks the
    /// characters around a name itself, as Swift's `\b` takes `Date.now.adding…` for one word.
    @Test func onlyTheMachineReadsTheTime() throws {
        let sources = Self.repository.appending(path: "Sources")
        let files = (FileManager.default.enumerator(atPath: sources.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".swift") && !$0.hasSuffix("/Machine.swift") }
        #expect(!files.isEmpty)
        for file in files {
            for (number, line) in try text("Sources/\(file)").split(separator: "\n", omittingEmptySubsequences: false).enumerated() where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                #expect(line.firstMatch(of: /(?:^|\W)(?:NS)?Date(?:\(\)|\.init\(\)|\.now(?!\w))|(?:^|[^\w])\.now(?!\w)|timeIntervalSinceNow|CFAbsoluteTimeGetCurrent|systemUptime|DispatchWallTime/) == nil, "Sources/\(file):\(number + 1) reads the clock: \(line)")
            }
        }
    }

    /// A hook waits only on `$` calls: Claude Code counts a hook's other waits against its 10 s, and drops a hook past it
    /// (docs/findings.md, *No budgets*). So no module-level promise is awaited, returned or chained on from anywhere in the
    /// hooks module, through a helper or not, but the two write chains whose links are the store's calls alone, which keep
    /// two runs ending together from losing each other's writes.
    @Test func noHookWaitsOnAModuleLevelPromise() throws {
        let register = try text("hooks/mod/register.ts")
        let promises = Set(register.matches(of: /(?m)^(?:let|const) (\w+)(?::[^=\n]*Promise[^=\n]*| = new Map<[^>]*Promise)/).map { String($0.1) })
        let storeChains: Set = ["ledgerWrites", "durationWrites"]
        #expect(promises.isSuperset(of: storeChains) && promises.contains("cardWrites"), "\(promises.sorted())")
        for name in promises.subtracting(storeChains) {
            // Waited on, returned, or chained on other than to append to it (`name = name.then(...)`).
            let waited = register.matches(of: try Regex("(?:await|return) \\(?\(name)\\b")).count
            let chained = register.matches(of: try Regex("\\b\(name)\\??\\.(?:then|catch|finally)\\(")).count
            let appended = register.matches(of: try Regex("\(name) = \(name)\\??\\.then\\(")).count
            let uses = waited + chained - appended
            #expect(uses == 0, "\(name) is waited on \(uses) times")
        }
        // The chains' links call no CLI: their wait is the store's alone.
        let writeLedger = try #require(register.firstMatch(of: /(?s)\nasync function writeLedger\(.*?\n\}/)?.output)
        #expect(!writeLedger.contains("answer") && !writeLedger.contains("xcrew(") && !writeLedger.contains("currentHead"))
    }

    /// No storage budget comes back: `xcrew space` sizes this project's MobileBuildMCP storage and measures it against no
    /// number, so no code, doc, script, workflow or skill names a budget for it or a variable that sets one; only the
    /// tests that say it stays gone and the changelog's history do (docs/findings.md, *No budgets*).
    @Test func noStorageBudgetComesBack() throws {
        let named = /XCREW_STORAGE_BUDGET_GB|StorageBudget|its budget of|past its budget|[Bb]udget of \d|\d ?GB budget/
        let saying: Set = ["Tests/ManifestTests/ManifestTests.swift", "Tests/XcrewCoreTests/ProjectStorageTests.swift", "CHANGELOG.md"]
        let files = try repositoryFiles { path in
            !saying.contains(path) && ([".swift", ".ts", ".md", ".yml", ".yaml", ".json", ".sh"].contains(where: path.hasSuffix) || path.hasPrefix("bin/") || path.hasPrefix("libexec/"))
        }
        var found: [String] = []
        for path in files {
            found += try text(path).matches(of: named).map { "\(path): \($0.output)" }
        }
        #expect(found.isEmpty, "\(found)")
    }

    /// No command is cut on time: no Swift call names a timeout, nothing passes a deadline in, and the only times kept
    /// are the runner's grace on a finished program's pipes and how long standard input may sit idle, which cut no work.
    @Test func noCommandIsCutOnTime() throws {
        let sources = Self.repository.appending(path: "Sources")
        let files = (FileManager.default.enumerator(atPath: sources.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".swift") }
        let kept: Set = ["grace", "idleLimit"]
        var named: [String] = []
        for file in files {
            let text = try text("Sources/\(file)")
            named += text.matches(of: /timeout:/).map { _ in "Sources/\(file): a timeout" }
            named += text.matches(of: /DeadlineRunner|XCREW_WITHIN_MS/).map { _ in "Sources/\(file): a deadline" }
            named += text.matches(of: /static let (\w+)(?:: Duration)? = (?:Duration)?\.(?:seconds|milliseconds)\(/).map { String($0.1) }.filter { !kept.contains($0) }.map { "Sources/\(file): \($0)" }
        }
        for file in ["libexec/xcrew", "libexec/mobilebuildmcp-server", "hooks/hooks.json"] where try text(file).contains("XCREW_WITHIN_MS") {
            named.append("\(file): a deadline")
        }
        #expect(named.isEmpty, "\(named)")
    }

    // MARK: mcs techpack

    /// A check's `fixCommand` is a fix its Swift check offers, so `mcs doctor` never runs another check's.
    @Test func techpackFixCommandsAreTheirChecksOwn() throws {
        let entries = try text("techpack.yaml").components(separatedBy: "  - type: shellScript").dropFirst()
        let core = Self.repository.appending(path: "Sources/XcrewCore")
        let files = (FileManager.default.enumerator(atPath: core.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".swift") }
        let sources = try Dictionary(uniqueKeysWithValues: files.map { (($0 as NSString).lastPathComponent, try text("Sources/XcrewCore/\($0)")) })
        for entry in entries {
            guard let fix = entry.firstMatch(of: /fixCommand: "([^"]+)"/)?.1,
                  let script = entry.firstMatch(of: /command: mcs\/checks\/([\w-]+)--([\w-]+)\.sh/) else { continue }
            let id = "\(script.1)/\(script.2)"
            let check = try #require(sources.values.first { $0.contains("let id = \"\(id)\"") }, "no check \(id)")
            // The check's own file, and the types it names, where its message may come from.
            let named = Set(check.matches(of: /\b([A-Z]\w+)\./).map { "\($0.1).swift" })
            let offered = [check] + named.compactMap { sources[$0] }
            #expect(offered.contains { $0.contains(String(fix)) }, "\(id)'s fixCommand isn't a fix its check offers: \(fix)")
        }
    }

    /// `xcrew/briefing-current` compares the session with the CLI that runs it, and under mcs that CLI is the pack's
    /// checkout, which can be a release behind the plugin the marketplace auto-updated.
    /// `mobilebuildmcp/config-loaded` asks for a restart of a Claude Code session, which `mcs doctor` in a terminal isn't.
    @Test func techpackHasEveryDoctorCheck() async throws {
        let techpack = try text("techpack.yaml")
        let listed = techpack.matches(of: /command: (mcs\/checks\/[\w.-]+\.sh)/).map { String($0.1) }
        let pluginOnly: Set = ["xcrew/briefing-current", "mobilebuildmcp/config-loaded"]
        let checks = Doctor.checks.filter { !pluginOnly.contains($0.id) }
        #expect(checks.count == Doctor.checks.count - pluginOnly.count)
        #expect(listed.count == checks.count)
        for id in pluginOnly {
            #expect(!FileManager.default.fileExists(atPath: Self.repository.appending(path: "mcs/checks/\(id.replacingOccurrences(of: "/", with: "--")).sh").path), "\(id)")
        }
        for check in checks {
            let wrapper = "mcs/checks/\(check.id.replacingOccurrences(of: "/", with: "--")).sh"
            #expect(listed.contains(wrapper), "\(check.id) missing from techpack.yaml")
            #expect(FileManager.default.isExecutableFile(atPath: Self.repository.appending(path: wrapper).path), "\(wrapper)")
            #expect(try text(wrapper).contains("doctor --check \(check.id)\n"), "\(wrapper)")
        }
    }

    /// mcs asks only for the workspace; the simulator defaults to the newest iPhone, `xcrew setup` finds
    /// the unit-test scheme, and `/xcrew:setup` finds the others instead of having them typed in.
    @Test func techpackAsksOnlyForTheWorkspace() async throws {
        let keys = try text("techpack.yaml").matches(of: /- key: (\w+)/).map { String($0.1) }
        #expect(keys == ["PROJECT"])
        #expect(Set(keys).isSubset(of: Set(SetupCommand.mcsKeys.values)), "a prompt no setup option reads")
    }

    /// mcs offers the workspaces and projects it finds; xcrew must recognise the same ones.
    @Test func techpackDetectsTheContainersXcrewDoes() throws {
        let patterns = try text("techpack.yaml").matches(of: /^\s+- "(\*\.xc\w+)"$/.anchorsMatchLineEndings()).map { String($0.1) }
        #expect(patterns == Project.containerExtensions.map { "*\($0)" })
    }

    @Test func techpackConfiguresThroughTheCLI() async throws {
        let techpack = try text("techpack.yaml")
        #expect(techpack.contains("script: mcs/configure.sh"))
        #expect(try text("mcs/configure.sh").contains("libexec/xcrew\" setup"))
        #expect(techpack.contains("brew: getsentry/xcodebuildmcp/mobilebuildmcp"))
    }

    // MARK: Plugin identity

    @Test func marketplaceVersionIsOneEverywhere() throws {
        let version = XcrewVersion.current
        #expect(try json(".claude-plugin/plugin.json")["version"] as? String == version)
        #expect(try text("CHANGELOG.md").contains("\n## \(version)"))
    }

    /// CHANGELOG.md holds `## Unreleased` at most once and on top, then each release once, dated, newest first. The
    /// release workflow publishes the section under the tag's heading, so an entry filed under the wrong heading ships
    /// as another release's notes.
    @Test func changelogListsEachReleaseOnceNewestFirst() throws {
        let headings = try text("CHANGELOG.md").matches(of: /\n## (.+)/).map { String($0.1) }
        let releases = headings.first == "Unreleased" ? Array(headings.dropFirst()) : headings
        #expect(!releases.contains("Unreleased"), "\(headings)")
        let versions = releases.map { heading in
            heading.wholeMatch(of: /(\d+)\.(\d+)\.(\d+) — \d{4}-\d{2}-\d{2}/).map { [Int($0.1)!, Int($0.2)!, Int($0.3)!] }
        }
        #expect(!versions.contains(nil), "\(releases)")
        let misplaced = zip(releases, zip(versions, versions.dropFirst())).filter { _, pair in
            guard let newer = pair.0, let older = pair.1 else { return false }
            return !older.lexicographicallyPrecedes(newer)
        }.map(\.0)
        #expect(misplaced.isEmpty, "\(misplaced)")
    }

    /// The shim states the first build's time; the measurements behind it are in docs/findings.md, *Toolchains*.
    @Test func listingAgreesWithTheShimOnTheFirstBuildTime() throws {
        let range = try #require(try text("libexec/xcrew").firstMatch(of: /building the CLI for this version \(once, (.+) s\)/)?.1)
        #expect(try text("README.md").contains("builds Xcrew's small Swift CLI, \(range) seconds, once per version"))
    }

    /// mcs adds the marketplace from the plugin's repository and installs the plugin by the name its marketplace declares,
    /// the id a direct install gets.
    @Test func techpackInstallsThePluginFromTheMarketplace() throws {
        let manifest = try json(".claude-plugin/plugin.json")
        let name = try #require(manifest["name"] as? String)
        let repository = try #require((manifest["repository"] as? String)?.replacing("https://github.com/", with: ""))
        #expect(try text("techpack.yaml").contains("plugin: \"\(name)@\(repository)\"\n"))
    }

    /// mcs reads a change under an `ignore:` entry as noise and never says an update is out for it. The plugin-only paths
    /// update through the marketplace, so a change there announces no pack update.
    @Test func techpackNoticesEveryChangeToWhatThePackRuns() throws {
        let techpack = try text("techpack.yaml")
        let ignored = techpack.firstMatch(of: /\nignore:\n((?:\s+(?:-|#).*\n)+)/).map { String($0.1) } ?? ""
        let entries = ignored.matches(of: /- (\S+)/).map { String($0.1) }
        func isIgnored(_ path: String) -> Bool { entries.contains { path.hasPrefix($0) || $0.hasPrefix(path) } }
        let manifests = try [".claude-plugin/plugin.json", "hooks/hooks.json"].map(text).joined()
        let launched = manifests.matches(of: /\$\{CLAUDE_PLUGIN_ROOT\}\/([\w.-]+\/)/).map { String($0.1) }
        let types = try #require((try json(".claude-plugin/plugin.json")["types"] as? String)?.split(separator: "/").dropFirst().first)
        // Claude Code's plugin layout.
        let plugin = Set([".claude-plugin/", "hooks/", "skills/", "context/", "\(types)/"] + launched)
        let scripts = techpack.matches(of: /(?:script|command): ([\w.\/-]+\.sh)/).map { String($0.1) }
        let invoked = try scripts.map(text).joined().matches(of: /\.\.\/(?:\.\.\/)*([\w.-]+\/)/).map { String($0.1) }
        // What libexec/xcrew builds from.
        let pack = Set(scripts.compactMap { $0.split(separator: "/").first.map { "\($0)/" } } + invoked + ["Package.swift", "Sources/"])
        #expect(pack.isSuperset(of: ["mcs/", "libexec/"]) && plugin.isSuperset(of: ["libexec/", "types/"]))
        for path in pack { #expect(!isIgnored(path), "\(path)") }
        for path in plugin.subtracting(pack) { #expect(isIgnored(path), "\(path)") }
    }

    /// The plugin directory refuses a plugin with files in its `bin/` folder, so the launcher lives in `libexec/` and is
    /// run by its path (docs/findings.md, *The launcher's folder*).
    /// The CLI's notes and the mod's answers name one launcher, the one the plugin's hooks run.
    @Test func theSwiftAndTheModNameOneLauncher() throws {
        let machine = Machine(environment: ["XCREW_ROOT": "/plugins/xcrew"], home: URL(fileURLWithPath: "/nonexistent-home"), runner: FakeRunner(), files: RootedFiles(roots: []))
        #expect(CLICommand(on: machine)("doctor") == "/plugins/xcrew/libexec/xcrew doctor")
        #expect(try text("hooks/mod/cli.ts").contains("return `${pluginRoot}/libexec/xcrew`"))
        #expect(Self.launcher == #""${CLAUDE_PLUGIN_ROOT}/libexec/xcrew""#)
    }

    @Test func nothingShipsInBin() {
        #expect(!FileManager.default.fileExists(atPath: Self.repository.appending(path: "bin").path))
        #expect(FileManager.default.isExecutableFile(atPath: Self.repository.appending(path: "libexec/xcrew").path))
    }

    /// A note names the CLI by its full path from `CLAUDE_PLUGIN_ROOT` or `XCREW_ROOT`, and by its bare name, which no
    /// `PATH` has, only without either: every way the plugin starts the CLI sets one.
    @Test func everyWayThePluginStartsTheCLISetsItsRoot() throws {
        // Claude Code sets CLAUDE_PLUGIN_ROOT for a plugin hook, and each of the plugin's hooks starts the launcher.
        let hooks = try text("hooks/hooks.json").matches(of: /"command": "([^"\\]*(?:\\.[^"\\]*)*)"/).map { String($0.1) }
        #expect(!hooks.isEmpty)
        for command in hooks { #expect(command.hasPrefix(#"\"${CLAUDE_PLUGIN_ROOT}/libexec/xcrew\" "#), "\(command)") }
        // The launcher hands the built CLI its root, on each of its ways to start it.
        let shim = try text("libexec/xcrew")
        let starts = shim.matches(of: /exec "\$binary"/).count
        #expect(starts > 0 && shim.matches(of: /XCREW_ROOT=\$root exec "\$binary"/).count == starts)
        // The mod starts the built CLI, or the launcher, in one place, with its root.
        let mod = try FileManager.default.contentsOfDirectory(atPath: Self.repository.appending(path: "hooks/mod").path).filter { $0.hasSuffix(".ts") && !$0.hasSuffix(".test.ts") }
        let spawns = try mod.flatMap { try text("hooks/mod/\($0)").matches(of: /spawn\(\{[^\n]*/).map { String($0.0) } }
        #expect(!spawns.isEmpty)
        for spawn in spawns { #expect(spawn.contains("env: { XCREW_ROOT: root, "), "\(spawn)") }
        // A skill runs the launcher by the path Claude Code fills in; the launcher sets the root itself.
        for skill in ["skills/setup/SKILL.md", "skills/reference/SKILL.md"] {
            #expect(try text(skill).contains("`\(Self.launcher) "), "\(skill)")
        }
    }

    /// Claude's Bash tool has no plugin folder on its `PATH`, so what Claude reads never names a bare `xcrew <command>`.
    @Test func whatClaudeReadsNamesNoBareCLI() throws {
        let commands = Set(CLI.commands.map(\.name))
        for file in ["skills/setup/SKILL.md", "skills/reference/SKILL.md", "context/routing.md"] {
            let bare = try text(file).matches(of: /`xcrew ([a-z-]+)/).map { String($0.1) }.filter(commands.contains)
            #expect(bare.isEmpty, "\(file) names `xcrew \(bare.joined(separator: ", "))`")
        }
        // The CLI's notes and the mod's answers: code in a string, outside comments.
        let sources = ["Sources", "hooks/mod"].flatMap { folder in
            (FileManager.default.enumerator(atPath: Self.repository.appending(path: folder).path)?.allObjects as? [String] ?? [])
                .filter { ($0.hasSuffix(".swift") || $0.hasSuffix(".ts")) && !$0.hasSuffix(".test.ts") }.map { "\(folder)/\($0)" }
        }
        #expect(sources.count > 10)
        for file in sources {
            for line in try text(file).split(separator: "\n") where !["/", "*"].contains(where: line.trimmingCharacters(in: .whitespaces).hasPrefix) {
                let bare = line.matches(of: try Regex(#"["'][^"']*`xcrew ([a-z-]+)"#)).compactMap { $0.output[1].substring.map(String.init) }.filter(commands.contains)
                #expect(bare.isEmpty, "\(file): \(line)")
            }
        }
    }

    /// The branch the marketplace installs, which releases move.
    func installedBranch() throws -> String {
        let plugins = try #require(try json(".claude-plugin/marketplace.json")["plugins"] as? [[String: Any]])
        return try #require((plugins.first?["source"] as? [String: String])?["ref"])
    }

    /// The pack's checkout runs the doctor checks and setup; added at the branch the marketplace installs, it reaches the
    /// release the plugin auto-updated to at the next mcs update.
    @Test func techpackInstallsFollowTheBranchTheMarketplaceDoes() throws {
        let branch = try installedBranch()
        #expect(try text("README.md").contains("mcs pack add breferrari/xcrew --ref \(branch) && mcs sync"))
    }

    @Test func marketplaceAndPluginAgree() async throws {
        #expect(try json(".claude-plugin/plugin.json")["name"] as? String == "xcrew")
        let plugins = try #require(try json(".claude-plugin/marketplace.json")["plugins"] as? [[String: Any]])
        #expect(plugins.map { $0["name"] as? String } == ["xcrew"])
    }

    /// Installs follow `stable`, which only the release workflow moves, to a tag it accepted: a relative source would
    /// install main's HEAD under the last release's version.
    @Test func marketplaceInstallsTheStableBranch() throws {
        let repository = try #require((try json(".claude-plugin/plugin.json")["repository"] as? String)?.replacing("https://github.com/", with: ""))
        let plugins = try #require(try json(".claude-plugin/marketplace.json")["plugins"] as? [[String: Any]])
        let source = plugins.first?["source"] as? [String: String]
        #expect(source == ["source": "github", "repo": repository, "ref": "stable"])
    }

    /// The release workflow moves `stable` only after every check on the tag passed, and before it publishes, so
    /// `xcrew doctor` never names a release installs can't reach. GitHub makes the move only as a fast-forward, and
    /// write access is granted to that job alone; a rerun gets past both steps.
    @Test func onlyAnAcceptedReleaseMovesStable() throws {
        let release = try text(".github/workflows/release.yml")
        #expect(!release.contains("\npermissions:"), "permissions belong to the job, not the workflow")
        #expect(release.contains(#/\n    permissions:\n(?:      \S.*\n)*      contents: write\n/#))
        let steps = release.components(separatedBy: "\n      - ")
        let move = try #require(steps.firstIndex { $0.contains("refs/heads/stable") })
        #expect(steps[move].contains(#"gh api -X PATCH "repos/$GITHUB_REPOSITORY/git/refs/heads/stable" -f sha="$GITHUB_SHA" -F force=false"#))
        #expect(steps[..<move].contains { $0.contains("is what its pull request tested") })
        let publish = try #require(steps.firstIndex { $0.contains("gh release create") })
        #expect(publish > move)
        #expect(steps[publish].contains(#"gh release view "$GITHUB_REF_NAME""#))
        for forced in ["force=true", "--force", #""+"#, "continue-on-error"] { #expect(!release.contains(forced), "\(forced)") }
    }

    /// Every place that reads or moves the branch installs follow names the one the marketplace does.
    @Test(arguments: [".github/workflows/release.yml", ".github/workflows/canary.yml", "scripts/release.sh"])
    func marketplaceBranchIsNamedWhereverItMoves(_ file: String) throws {
        let branch = try installedBranch()
        let text = try text(file)
        #expect(text.contains("refs/heads/\(branch)") || text.contains("...\(branch)"), "\(file)")
    }
}

/// The mod's boundary (docs/architecture.md, *The mod's boundary*): it hooks, draws, keeps state
/// and times calls, and hands everything it reads to the Swift CLI. These fail when logic drifts
/// back into TypeScript.
@Suite struct ModBoundaryTests {
    /// The mod's own sources: tests and their fixtures and helpers aren't the mod.
    static func sources() throws -> [(name: String, text: String)] {
        let folder = ManifestTests.repository.appending(path: "hooks/mod")
        return try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
            .filter { $0.hasSuffix(".ts") && !$0.hasSuffix(".test.ts") && !["fixtures.ts", "testing.ts"].contains($0) }
            .map { ($0, try String(contentsOf: folder.appending(path: $0), encoding: .utf8)) }
    }

    /// Files using `pattern` other than those allowed it.
    static func offenders(_ pattern: some RegexComponent, allowed: Set<String>) throws -> [String] {
        try sources().filter { !allowed.contains($0.name) && $0.text.contains(pattern) }.map(\.name)
    }

    /// The plugin directory reads `$` only in the hooks module: it may go, whole, to a function declared at the top
    /// of the same file, never to a function another file exports. See docs/architecture.md.
    @Test func onlyTheHooksModuleUsesTheModsAPI() throws {
        #expect(try Self.offenders(/\$\.[a-z]+|EngineInterface|[(,]\s*\$\s*[,)]/, allowed: ["register.ts"]) == [])
    }

    /// Every hook is registered in the hooks module.
    @Test func onlyTheHooksModuleRegistersHooks() throws {
        #expect(try Self.offenders(/(?:^|[^\w.$])on\(['"`]|: On\b/, allowed: ["register.ts"]) == [])
        let register = try #require(try Self.sources().first { $0.name == "register.ts" }).text
        #expect(register.contains(/(?m)^[ \t]*on\(['"]/))
    }

    /// The directory's rule (`DirectoryRule`) read on snippets, so the test below holds the mod to what the rule says,
    /// not to what the reader happens to do. A helper that takes `$` is a breach whatever its name.
    @Test func theDirectoryRuleReadsEachUseOfDollarAndOn() {
        let module = #"""
        import { atom, read, update } from 'claude-code'
        export const register: Register = (on) => {
          on('session.start', async ($, e, next) => {
            await $.ui.status('x') // $.plugin.root in a comment
            const said = `${$.session.cwd} and '$.x'`
            return helper($, read($, state), /\$.plugin/)
          })
          on('tool.call', { tool: 'a' }, async $ => ({ result: await helper($) }))
          const root = $.plugin.root
          other.helper($)
          imported($)
          const alias = $
          void on
          void helper($).catch(() => undefined)
          await update($, state, () => 1).then(() => true)
          const surfaces = $.session.surfaces
          const half = margin / 2; imported($)
          imported($)
          on('x', async ($, e, next) => next(e))
          return ok ? imported($) : undefined
          void helper($)['catch'](() => undefined)
          void helper($)(1)
          on('tool.call', async (engine, e, next) => next(e))
          on('y', async ({ ui }, e, next) => next(e))
          void (await helper($)).x
          void helper($)!.x
          const pick = ok ? imported($) : y => y
          atom($)
          on('z', { tool: { name: 'a' } }, async (engine, e, next) => next(e))
          on("w", matcher, async engine => next(e))
          on('v', function (engine, e, next) { return next(e) })
          on('u', async ($, e, next) => next(e)).catch(async (engine, e, next) => next(e))
          void quietly(() => helper($)).then(() => 1)
          void next(e).catch(async (error: unknown) => error)
          void (helper($) || fallback).y
          void g<T>(() => helper($)).then(() => 1)
          on('t', async (engine, e, next) => next(e),
          )
          void quietly(() => $.clock.now())
          void $.clock.after(1, () => $.ui.status('y'))
          const held = await $.state.get<Held>(REF)
          void $.ui.close({ id }).catch(() => undefined)
          const a = ($).ui.status('x')
          const b = $!.ui.status('x')
          const c = $?.ui.status('x')
          const d = ($ as X).ui.status('x')
          const f = $['ui'].status('x')
          const g = $.ui['status']('x')
          takesTheAPI($)
          void (await $.clock.now()).toFixed()
          const spawn = (request: Request) => $.process.spawn(request)
        }
        async function helper($: EngineInterface, n?: number): Promise<void> { return update($, state, () => n) }
        async function other(engine: EngineInterface) { return 1 }
        async function third(engine?: EngineInterface) { return 1 }
        async function fourth(x: CoreEngineInterface) { return 1 }
        function takesTheAPI($: EngineInterface): Promise<{ a: 1 }> {
          return quietly(() => takesTheAPI($))
        }
        const later = $
        """#
        #expect(DirectoryRule.breaches(in: module).map(\.description) == [
            "5: const said = `${$.session.cwd} and '$.x'`",
            "6: return helper($, read($, state), /\\$.plugin/)",
            "8: on('tool.call', { tool: 'a' }, async $ => ({ result: await helper($) }))",
            "10: other.helper($)",
            "11: imported($)",
            "12: const alias = $",
            "13: void on",
            "14: void helper($).catch(() => undefined)",
            "15: await update($, state, () => 1).then(() => true)",
            "16: const surfaces = $.session.surfaces",
            "17: const half = margin / 2; imported($)",
            "18: imported($)",
            "20: return ok ? imported($) : undefined",
            "21: void helper($)['catch'](() => undefined)",
            "22: void helper($)(1)",
            "23: on('tool.call', async (engine, e, next) => next(e))",
            "24: on('y', async ({ ui }, e, next) => next(e))",
            "25: void (await helper($)).x",
            "26: void helper($)!.x",
            "27: const pick = ok ? imported($) : y => y",
            "28: atom($)",
            "29: on('z', { tool: { name: 'a' } }, async (engine, e, next) => next(e))",
            "30: on(\"w\", matcher, async engine => next(e))",
            "31: on('v', function (engine, e, next) { return next(e) })",
            "32: on('u', async ($, e, next) => next(e)).catch(async (engine, e, next) => next(e))",
            "33: void quietly(() => helper($)).then(() => 1)",
            "35: void (helper($) || fallback).y",
            "36: void g<T>(() => helper($)).then(() => 1)",
            "37: on('t', async (engine, e, next) => next(e),",
            "42: void $.ui.close({ id }).catch(() => undefined)",
            "43: const a = ($).ui.status('x')",
            "44: const b = $!.ui.status('x')",
            "45: const c = $?.ui.status('x')",
            "46: const d = ($ as X).ui.status('x')",
            "47: const f = $['ui'].status('x')",
            "48: const g = $.ui['status']('x')",
            "49: takesTheAPI($)",
            "50: void (await $.clock.now()).toFixed()",
            "53: async function helper($: EngineInterface, n?: number): Promise<void> { return update($, state, () => n) }",
            "54: async function other(engine: EngineInterface) { return 1 }",
            "55: async function third(engine?: EngineInterface) { return 1 }",
            "56: async function fourth(x: CoreEngineInterface) { return 1 }",
            "57: function takesTheAPI($: EngineInterface): Promise<{ a: 1 }> {",
            "58: return quietly(() => takesTheAPI($))",
            "60: const later = $",
        ])
        // A part's type by its key is no API under another name; an array of the API is.
        let indexed = #"""
        function each(engines: EngineInterface[]) { return engines }
        function part(now: EngineInterface['clock']['now']) { return now }
        """#
        #expect(DirectoryRule.breaches(in: indexed).map(\.line) == [1])
        // A registration the reader can't find the end of is one it can't read.
        #expect(DirectoryRule.breaches(in: "on('x', async ($) => {").map(\.line) == [1])
        // A file with Windows line endings is read line by line all the same.
        #expect(DirectoryRule.breaches(in: "imported($)\r\n// a comment\r\nimported($)").map(\.line) == [1, 3])
    }

    /// Every mod source meets the plugin directory's rule, which blocks a plugin whose hooks module breaks it. The
    /// directory reads the hooks module and the files it imports; tests and their helpers are none of them.
    @Test func everyModSourceMeetsTheDirectoryRule() throws {
        let sources = try Self.sources()
        #expect(sources.contains { $0.name == "register.ts" })
        for source in sources {
            let breaches = DirectoryRule.breaches(in: source.text)
            #expect(breaches.isEmpty, "\(source.name): \(breaches)")
        }
        // No top-level function of the hooks module takes `$`, so none is named like a binding in a hook: the directory
        // reads a name without regard to scope.
        let register = DirectoryRule.blanked(try #require(sources.first { $0.name == "register.ts" }).text)
        #expect(register.matches(of: /(?m)^(?:export )?(?:async )?function (\w+)\s*\(\s*\$/).isEmpty)
    }

    /// Reading named fields of a server's JSON answer is fine where the mod keeps what it learns; parsing text isn't.
    @Test func onlyTheCLIWrapperAndContextReadJSON() throws {
        #expect(try Self.offenders(/JSON\.parse\(/, allowed: ["cli.ts", "context.ts"]) == [])
    }

    /// Claude Code stops a hook's or a call's CLI with SIGTERM, a person's Ctrl-C sends SIGINT: either cancels the CLI's
    /// work, so the programs it started stop with it.
    @Test func theCLIStopsWhatItStartedOnSIGTERMAndSIGINT() throws {
        let main = try String(contentsOf: ManifestTests.repository.appending(path: "Sources/xcrew/main.swift"), encoding: .utf8)
        #expect(main.contains("Interruption.run(on: [SIGTERM, SIGINT])"))
    }

    /// The canary reads the release workflow's runs, which its token reads only with `actions: read`; without it the
    /// read fails, and the canary fails with that reason.
    @Test func theCanaryMayReadTheReleaseRuns() throws {
        let canary = try String(contentsOf: ManifestTests.repository.appending(path: ".github/workflows/canary.yml"), encoding: .utf8)
        #expect(canary.contains("\n  actions: read\n"))
    }

    /// The CLI says what it waits on with a prefix the mod reads to show the line, and to tell it from a failure's reason.
    @Test func theCLIAndTheModNameOneProgressPrefix() throws {
        #expect(try #require(try Self.sources().first { $0.name == "cli.ts" }).text.contains("\nexport const PROGRESS_PREFIX = '\(Progress.prefix)'\n"))
    }

    /// The mod starts a process from one place, spawned to its end: `start`, which runs only the shim or the build the
    /// shim names. `$.process.spawn` is spelled only in the one-call closure a hook hands it, and `cli.ts` decides which
    /// program and reads what comes back.
    @Test func theModStartsOnlyTheCLIFromOnePlace() throws {
        let register = DirectoryRule.blanked(try #require(try Self.sources().first { $0.name == "register.ts" }).text)
        let sources = try Self.sources().map { DirectoryRule.blanked($0.text) }.joined()
        #expect(sources.matches(of: /\$\.process\.run\(/).isEmpty, "a process run under the API's own time")
        let spawns = sources.matches(of: /\$\.process\.spawn\(/).count
        #expect(spawns > 0)
        // Each a closure that only passes its argument on.
        #expect(register.matches(of: /spawn:\s*(\w+)\s*=>\s*\$\.process\.spawn\(\s*\1\s*\)/).count == spawns)
        let start = try #require(register.firstMatch(of: /(?ms)^async function start\(.*?^}/))
        // Every call of a spawn, as a name or a member, other than the one a closure makes on `$`.
        let called = register.matches(of: /(\$\.process\.)?spawn\s*(?:\?\.)?\(/).filter { call in
            let before = register[..<call.range.lowerBound].last
            return call.1 == nil && !(before.map { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "$" } ?? false)
        }
        #expect(!called.isEmpty && called.allSatisfy { start.range.contains($0.range.lowerBound) }, "spawn called outside start")
        // Every call of start names its program: the shim, or the build the shim names.
        let starts = register.matches(of: /(?:^|[^\w$.])start\s*(?:\?\.)?\(/).count - register.matches(of: /function\s+start\s*\(/).count
        let programs = register.matches(of: /(?:^|[^\w$.])start\s*(?:\?\.)?\(\s*\{[^}]*\},\s*([^,]+),/).map { String($0.1) }
        #expect(programs.count == starts && Set(programs) == ["shimPath(root)", "binary"])
        #expect(register.contains(/const binary = await quietly\(\(\) => build\(/))
    }

    /// A hook declares the capabilities it writes out before it reaches any: a closure that names `reach` above its
    /// `const reach` compiles, and throws when it runs, which `quietly` would swallow.
    @Test func eachHookDeclaresItsReachBeforeUsingIt() throws {
        let module = DirectoryRule.blanked(try #require(try Self.sources().first { $0.name == "register.ts" }).text)
        let start = try #require(module.firstRange(of: /(?m)^export const register\b/))
        let end = try #require(module[start.upperBound...].firstRange(of: /(?m)^\}/))
        let hooks = module[start.upperBound..<end.lowerBound].split(separator: /(?m)^[ \t]*on\(/).dropFirst()
        #expect(hooks.count > 10)
        for hook in hooks {
            let named = hook.matches(of: /(?:^|[^\w$.])reach(?!\w)/)
            guard let first = named.first else { continue }
            let declared = hook.firstRange(of: /(?:const|let)\s+reach(?!\w)/)
            #expect(declared.map { $0.lowerBound <= first.range.lowerBound } ?? false, "a hook names reach before declaring it: \(hook.prefix(80))")
        }
    }

    /// A hook's pair for a value reaches that value and no other: `xValue`'s `get` and `set` both name the const `X`
    /// refers to, `wroteConfigValue` `WROTE_CONFIG`. A member's pair spells its address whole, with the key its const names.
    /// A setter that keeps some values with the conversation writes those with `lasts` at a call of its own, to the same
    /// address.
    @Test func eachStatePairReachesItsOwnValue() throws {
        let register = try #require(try Self.sources().first { $0.name == "register.ts" }).text
        let closures = DirectoryRule.blanked(register).matches(of: /\$\.state\.\w+\s*\(/).count
        let pairs = register.matches(of: /(\w+)Value: \{\s*get: [^\n]*?\$\.state\.get\(([^\n]*?)\),\s*set: [^\n]*?(?:\$\.state\.set\(([^\n]*?), value, \{ \.\.\.options, lasts: 'transcript' \}\) : )?\$\.state\.set\(([^\n]*?), value, options\)\)?,?\s*\}/)
        let kept = pairs.filter { $0.3 != nil }.count
        #expect(!pairs.isEmpty && pairs.count * 2 + kept == closures)
        for pair in pairs {
            let constant = String(pair.1).map { $0.isUppercase ? "_\($0)" : "\($0)" }.joined().uppercased()
            let address = String(pair.2)
            #expect(String(pair.4) == address, "\(pair.output.0)")
            if let keptAddress = pair.3 { #expect(String(keptAddress) == address, "\(pair.output.0)") }
            guard address.hasPrefix("{") else {
                #expect(address == constant, "\(pair.output.0)")
                continue
            }
            let key = try #require(register.firstMatch(of: try Regex("const \(constant) = \\{ plugin: 'xcrew', key: '(\\w+)' \\}")), "no const \(constant)").output[1].substring
            #expect(address == "{ plugin: 'xcrew', key: '\(key ?? "")', id }", "\(pair.output.0)")
        }
    }

    @Test func onlyToolNamesAreMatchedByPattern() throws {
        #expect(try Self.offenders(/\.exec\(|\.test\(|\.match\(|\.matchAll\(|new RegExp|\.replace\(\//, allowed: ["tools.ts"]) == [])
    }

    @Test func theModTouchesNoFiles() throws {
        #expect(try Self.offenders(/\$\.fs\./, allowed: []) == [])
    }
}
