import Foundation

/// The test plans a project's shared schemes name that test under more than one configuration, so a test can fail under
/// one and pass under another: those they run by default, or every one. Read from the schemes `TestSchemes` reads, never
/// by walking the whole tree.
public enum TestPlans {
    struct Configured: Sendable, Equatable {
        let plan: String
        /// The plan's file.
        let file: String
        /// The schemes whose default it is, each once, in the order their names sort.
        let schemes: [String]
        let configurations: [String]
        /// The schemes that name it without it being their default, each once, in the order their names sort.
        var namedBy: [String] = []

        /// The plan, every scheme that runs it by default and every one that only names it, and its configurations, in a
        /// sentence: what a test result and `xcrew plans` say.
        var sentence: String { sentence(countedFor: nil) }

        /// The same with the schemes counted and `cli`'s `plans` named for them, when `cli` is given: the briefing's, which
        /// a large app's schemes would carry past the cap on a session-start hook's context.
        func sentence(countedFor cli: CLICommand?) -> String {
            let group = { (names: [String]) in
                let noun = names.count == 1 ? "scheme" : "schemes"
                return cli == nil ? "\(noun) " + String(ResultBundle.listed(names.map { "`\($0)`" }).dropFirst(2)) : "\(names.count) \(noun)"
            }
            let pointer = cli.map { " (`\($0("plans"))` names \(schemes.count + namedBy.count == 1 ? "it" : "them"))" } ?? ""
            let defaults = "the default of \(group(schemes))"
            let whose = if namedBy.isEmpty {
                ", \(defaults)\(pointer),"
            } else if schemes.isEmpty {
                ", which \(group(namedBy)) \(namedBy.count == 1 ? "names" : "name") but \(namedBy.count == 1 ? "doesn't" : "don't") run by default\(pointer),"
            } else {
                ", \(defaults) and named by \(group(namedBy))\(pointer),"
            }
            return "Test plan `\(plan)`\(whose) runs each test under each of its configurations\(ResultBundle.listed(configurations))."
        }
    }

    /// Every plan of several configurations the project's schemes name, a line each with every scheme it's the default of
    /// and every other that names it, as `xcrew plans` prints them; nil when there's none.
    public static func listing(for project: Project) -> String? {
        let plans = configured(containers: project.repositoryContainers, everyNamed: true)
        return plans.isEmpty ? nil : plans.map { $0.sentence }.joined(separator: "\n")
    }

    /// The plan of several configurations a scheme runs by default, if any, from the project's containers.
    static func configured(forScheme scheme: String, in project: Project) -> Configured? {
        configured(containers: project.repositoryContainers).first { $0.schemes.contains(scheme) }
    }

    /// Each such plan once, in the order of the first scheme that names it, from these containers and the projects their
    /// workspaces list, every shared scheme read, however many: each plan file read once, whichever schemes name it. The
    /// plans schemes run by default, the one a run takes when none is named, or with `everyNamed` every plan they name.
    static func configured(containers: [URL], everyNamed: Bool = false) -> [Configured] {
        var order: [String] = []
        var plans: [String: (name: String, file: String, configurations: [String], schemes: Set<String>, namedBy: Set<String>)] = [:]
        for container in TestSchemes.containers(from: containers) {
            let base = container.deletingLastPathComponent()
            for file in TestSchemes.sharedSchemeFiles(of: container) {
                guard let scheme = TestSchemes.parse(scheme: file) else { continue }
                let references = ((try? scheme.document.nodes(forXPath: "//TestAction/TestPlans/TestPlanReference")) ?? []).compactMap { $0 as? XMLElement }
                // The plan a run takes when none is named: the default, or the only one.
                let taken = references.first(where: { $0.attribute(forName: "default")?.stringValue == "YES" }) ?? (references.count == 1 ? references.first : nil)
                for reference in references where everyNamed || reference === taken {
                    guard let location = reference.attribute(forName: "reference")?.stringValue else { continue }
                    let plan = TestSchemes.resolve(location, from: base)
                    let key = TestSchemes.key(plan)
                    if plans[key] == nil {
                        let names = (TestSchemes.plan(at: plan)?["configurations"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
                        plans[key] = (plan.deletingPathExtension().lastPathComponent, plan.path, names, [], [])
                        order.append(key)
                    }
                    if reference === taken { plans[key]?.schemes.insert(scheme.name) } else { plans[key]?.namedBy.insert(scheme.name) }
                }
            }
        }
        return order.compactMap { key -> Configured? in
            guard let found = plans[key], found.configurations.count > 1 else { return nil }
            return Configured(plan: found.name, file: found.file, schemes: found.schemes.sorted(), configurations: found.configurations, namedBy: found.namedBy.subtracting(found.schemes).sorted())
        }
    }
}
