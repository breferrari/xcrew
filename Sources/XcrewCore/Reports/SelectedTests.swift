import Foundation

/// Which of a run's selected tests, MobileBuildMCP's `Target/Suite/test` selectors, its result bundle lists. A selector
/// names a target, a suite or a test, and is listed when its names after the target are a run of a listed test's suites
/// and function, in order. Functions are compared without `()` or argument labels, so a parameterized test's cases are
/// its one function; a nested suite's test matches from any depth, as MobileBuildMCP names it by its innermost suite.
enum SelectedTests {
    /// The selectors in `selected` that name no test in `list`, in their order; nil when `list` isn't a test list.
    static func unlisted(_ selected: [String], in list: TestList) -> [String]? {
        guard list.isListing else { return nil }
        let listed = names(in: list)
        return selected.filter { !listed.contains(key($0.split(separator: "/").map(String.init))) }
    }

    /// Every selector that names a test in `list`: each test's target, alone and before each run of its suites and
    /// function.
    static func names(in list: TestList) -> Set<String> {
        var names: Set<String> = []
        for bundle in list.nodes where (bundle["nodeType"] as? String)?.hasSuffix("test bundle") == true {
            guard let target = bundle["name"] as? String else { continue }
            names.insert(target)
            for node in ResultBundle.nodes(bundle["children"]) where node["nodeType"] as? String == "Test Case" {
                guard let id = node["nodeIdentifier"] as? String else { continue }
                let path = id.split(separator: "/").map(String.init)
                for start in path.indices {
                    for end in start..<path.count { names.insert(key([target] + path[start...end])) }
                }
            }
        }
        return names
    }

    /// A selector's names joined as one, each function without `()` or argument labels: `parameterised(value:)` is
    /// `parameterised`.
    static func key(_ names: some Sequence<String>) -> String {
        names.map { name in name.firstIndex(of: "(").map { String(name[..<$0]) } ?? name }.joined(separator: "/")
    }
}
