import Foundation

/// What the setup form offers: the containers, the chosen container's shared schemes with what each builds and tests,
/// the installed simulators, what `xcrew setup` would pick, and the config as it is. Only shared schemes count, as for
/// setup's unit-test scheme; a project with none is the skill's, which can ask `xcodebuild -list`.
public struct SetupChoices: Sendable, Equatable, Codable {
    /// What a scheme does, from its build and test entries and their targets' product types.
    public enum Role: String, Sendable, Codable {
        /// It builds an app for running.
        case app
        case unitTests = "unit-tests"
        case uiTests = "ui-tests"
    }

    public struct Scheme: Sendable, Equatable, Codable {
        public let name: String
        /// Its container, from the root.
        public let container: String
        public let roles: [Role]
        /// The app it builds for running and launches, else the first it builds for running; absent when it builds none.
        public var app: String?
        /// The project that holds `app`, as the scheme names it, by its standardized path.
        var appProject: String?
        /// How many unit-test targets its test action runs by default; absent when none.
        public var unitTestTargets: Int?
        /// How many UI-test targets its test action runs by default; absent when none.
        public var uiTestTargets: Int?

        enum CodingKeys: String, CodingKey { case name, container, roles, app, unitTestTargets, uiTestTargets }
    }

    /// An installed simulator, once per name, on the newest runtime that has it.
    public struct Simulator: Sendable, Equatable, Codable {
        public let name: String
        /// The runtime's version, as in `27.2`.
        public let runtime: String
        /// Its device type has two built-in displays, where MobileBuildMCP's `screenshot` fails; absent otherwise.
        public var twoDisplays: Bool?
    }

    /// The form's starting picks, each passed to `xcrew setup` as an option: the choices the config's profiles hold for
    /// this container, else mcs's answers where there are some, else setup's own rules applied to these schemes and
    /// simulators.
    public struct Picks: Sendable, Equatable, Codable {
        public var appScheme: String?
        public var uiScheme: String?
        public var testScheme: String?
        /// The app scheme's app's `PRODUCT_BUNDLE_IDENTIFIER`, when the project gives it literally.
        public var bundleID: String?
        public var testSimulator: String?
        /// The app's simulator, when it isn't the test simulator.
        public var appSimulator: String?

        /// What the person chose, as the config holds it: the profiles xcrew writes, `unit`, `app` and `ui`, or with
        /// none, the session defaults' simulator; nil when the config has neither.
        public static func chosen(in yaml: String) -> Picks? {
            let names = ConfigRenderer.profiles(in: yaml).names
            guard !names.isEmpty else {
                guard let simulator = ConfigRenderer.setting("simulatorName", profile: ConfigRenderer.globalProfile, in: yaml) else { return nil }
                var picks = Picks()
                picks.testSimulator = simulator
                return picks
            }
            func value(_ key: String, of profile: String) -> String? {
                names.contains(profile) ? ConfigRenderer.setting(key, profile: profile, in: yaml) : nil
            }
            var picks = Picks()
            picks.appScheme = value("scheme", of: "app")
            picks.uiScheme = value("scheme", of: "ui")
            picks.testScheme = value("scheme", of: "unit")
            picks.bundleID = value("bundleId", of: "app")
            // The app and UI-test profiles share the app's simulator, as setup writes them.
            let appSimulator = value("simulatorName", of: "app") ?? value("simulatorName", of: "ui")
            picks.testSimulator = value("simulatorName", of: "unit") ?? appSimulator
            picks.appSimulator = appSimulator == picks.testSimulator ? nil : appSimulator
            return picks
        }

        /// The container the config builds, as the first profile naming one or its session defaults name it: from the
        /// root, as setup's containers are, or a full path when it's outside the root or named from the home folder. A
        /// profile MobileBuildMCP saved may name none.
        public static func container(in yaml: String, root: URL, home: URL) -> String? {
            let profiles = ConfigRenderer.profiles(in: yaml).names
            return (profiles.isEmpty ? [ConfigRenderer.globalProfile] : profiles).lazy.compactMap { profile in
                ["workspacePath", "projectPath"].lazy.compactMap { ConfigRenderer.setting($0, profile: profile, in: yaml) }.first
            }.first.map { spelled($0, root: root, home: home) }
        }

        /// A container as setup's containers are spelled, so two spellings of one compare equal: from the root without
        /// `./`, or a full path when it's outside the root; one named from the home folder is resolved.
        public static func spelled(_ container: String, root: URL, home: URL) -> String {
            let relative = ConfigRenderer.relative(ConfigRenderer.resolved(container, root: root, home: home), to: root)
            return relative.hasPrefix("./") ? String(relative.dropFirst(2)) : relative
        }
    }

    /// The config there is now.
    public struct Config: Sendable, Equatable, Codable {
        public enum Owner: String, Sendable, Codable {
            case xcrew
            /// xcrew wrote it and someone has edited its tool groups or server settings since.
            case edited
            /// Neither xcrew nor its marker: setup keeps it unless forced.
            case other
        }
        public let owner: Owner
        /// The scheme MobileBuildMCP builds with when a call names none.
        public var scheme: String?
        public var debuggerBackend: String?
    }

    public var container: String?
    public var containers: [String] = []
    public var containerProblem: String?
    public var schemes: [Scheme] = []
    public var picks = Picks()
    public var simulators: [Simulator] = []
    /// Absent when there's no config.
    public var config: Config?
    /// A linked git worktree, whose config is set up from the main checkout's; absent otherwise.
    public var worktree: Bool?
    /// Whether xcrew keeps only the newest finished test run's own bundle, as recorded for the repository.
    public var finishedTestBundles: FinishedTestBundlesChoice?

    /// The choices for `container`, a path from the root or a full one, or for none when `containerProblem` says why.
    /// The config's choices are its container's: another container starts from setup's own picks.
    public static func read(container: String?, containers: [String], containerProblem: String?, in project: Project, home: URL, catalog: SimulatorCatalog) -> SetupChoices {
        var choices = readWithoutConfig(container: container, containers: containers, containerProblem: containerProblem, in: project, home: home, catalog: catalog)
        guard choices.config != nil, let container, let yaml = try? String(contentsOf: project.mobileBuildMCPConfig, encoding: .utf8),
              Picks.container(in: yaml, root: project.root, home: home) == Picks.spelled(container, root: project.root, home: home),
              let chosen = Picks.chosen(in: yaml)
        else { return choices }
        let fallback = choices.picks.testSimulator
        // Session defaults alone hold a simulator and no scheme: setup's own scheme picks stand.
        if !ConfigRenderer.profiles(in: yaml).names.isEmpty { choices.picks = chosen }
        choices.picks.testSimulator = chosen.testSimulator ?? fallback
        return choices
    }

    static func readWithoutConfig(container: String?, containers: [String], containerProblem: String?, in project: Project, home: URL, catalog: SimulatorCatalog) -> SetupChoices {
        var choices = SetupChoices(container: container, containers: containers, containerProblem: containerProblem)
        choices.simulators = simulators(in: catalog)
        choices.picks.testSimulator = catalog.defaultIPhone
        if project.hasMobileBuildMCPConfig {
            let owner: Config.Owner = switch ConfigWriter.keeping(project) {
            case .keptEdited: .edited
            case .keptUnmanaged: .other
            default: .xcrew
            }
            let backend = (try? String(contentsOf: project.mobileBuildMCPConfig, encoding: .utf8)).flatMap(ConfigRenderer.debuggerBackend(in:))
            choices.config = Config(owner: owner, scheme: project.schemeToBuild, debuggerBackend: backend)
        }
        guard let container else { return choices }
        let url = URL(fileURLWithPath: ConfigRenderer.resolved(container, root: project.root, home: home))
        choices.schemes = schemes(of: url, from: ProjectLayout.canonical(project.root))
        // A workspace's scheme and its project's of one name are one choice, as `xcodebuild -scheme` takes them.
        var named = Set<String>()
        let apps = choices.schemes.filter { $0.roles.contains(.app) && named.insert($0.name).inserted }
        // Several schemes building apps: the one named for its app, when one is.
        let app = apps.count == 1 ? apps.first : apps.filter { $0.name == $0.app }.onlyOne
        choices.picks.appScheme = app?.name
        let ui = choices.schemes.filter { $0.roles.contains(.uiTests) }
        choices.picks.uiScheme = (app.flatMap { $0.roles.contains(.uiTests) ? $0 : nil } ?? ui.onlyOne)?.name
        let unitTests = Dictionary(choices.schemes.compactMap { scheme in scheme.unitTestTargets.map { (scheme.name, $0) } }, uniquingKeysWith: max)
        choices.picks.testScheme = TestSchemes.widest(unitTests, preferring: app?.name).onlyOne
        if let target = app?.app {
            // The project the scheme builds the app from first, then any that has a target of that name.
            let all = TestSchemes.containers(from: [url]).filter { Project.isXcodeProject($0.lastPathComponent) }
            let projects = all.filter { TestSchemes.key($0) == app?.appProject } + all.filter { TestSchemes.key($0) != app?.appProject }
            choices.picks.bundleID = projects.lazy.compactMap { try? ProjectGraph.read($0) }
                .compactMap { $0.settings[ProjectGraph.bundleIdentifier]?[target]?.literal }.first
        }
        return choices
    }

    /// The shared schemes of a container and the projects its workspace lists, each with its roles and test-target counts.
    static func schemes(of container: URL, from root: String) -> [Scheme] {
        let containers = TestSchemes.containers(from: [container])
        let type = TestSchemes.productTypeLookup(for: containers)
        return containers.flatMap { holder -> [Scheme] in
            let base = holder.deletingLastPathComponent()
            return TestSchemes.sharedSchemes(of: holder).map { name, document in
                let launched = (try? document.nodes(forXPath: "//LaunchAction/BuildableProductRunnable/BuildableReference/@BlueprintName"))?.first?.stringValue
                let references = (try? document.nodes(forXPath: "//BuildAction/BuildActionEntries/BuildActionEntry[@buildForRunning='YES']/BuildableReference")) ?? []
                let built = references.compactMap { $0 as? XMLElement }.compactMap { reference -> (target: String, project: String?)? in
                    guard let target = reference.attribute(forName: "BlueprintName")?.stringValue else { return nil }
                    let project = reference.attribute(forName: "ReferencedContainer")?.stringValue.map { TestSchemes.key(TestSchemes.resolve($0, from: base)) }
                    return type(target, project) == TestSchemes.application ? (target, project) : nil
                }
                let kinds = TestSchemes.tested(by: document, in: holder).testables.map { type($0.name, $0.project) }
                let app = built.first { $0.target == launched } ?? built.first
                var roles: [Role] = built.isEmpty ? [] : [.app]
                if kinds.contains(TestSchemes.unitTest) { roles.append(.unitTests) }
                if kinds.contains(TestSchemes.uiTest) { roles.append(.uiTests) }
                let byDefault = TestSchemes.runByDefault(by: document, in: holder).map { type($0.name, $0.project) }
                let (unitTests, uiTests) = (byDefault.count { $0 == TestSchemes.unitTest }, byDefault.count { $0 == TestSchemes.uiTest })
                return Scheme(name: name, container: ProjectLayout.path(ProjectLayout.canonical(holder), from: root), roles: roles, app: app?.target, appProject: app?.project ?? nil,
                              unitTestTargets: unitTests > 0 ? unitTests : nil, uiTestTargets: uiTests > 0 ? uiTests : nil)
            }
        }
    }

    /// The installed iOS simulators, each name once with its newest runtime: iPhones first, in numeric order.
    static func simulators(in catalog: SimulatorCatalog) -> [Simulator] {
        let iOS = Dictionary(grouping: catalog.devices.filter { $0.platform == "iOS" }, by: \.name)
        return iOS.map { name, devices in
            let newest = devices.map(\.runtimeVersion).max { Version($0) < Version($1) } ?? ""
            let twoDisplays = devices.contains(where: catalog.hasTwoDisplays)
            return Simulator(name: name, runtime: newest, twoDisplays: twoDisplays ? true : nil)
        }.sorted { first, second in
            let (a, b) = (first.name.hasPrefix("iPhone"), second.name.hasPrefix("iPhone"))
            return a != b ? a : first.name.localizedStandardCompare(second.name) == .orderedAscending
        }
    }
}

private extension Array {
    /// The element when there's exactly one.
    var onlyOne: Element? { count == 1 ? first : nil }
}
