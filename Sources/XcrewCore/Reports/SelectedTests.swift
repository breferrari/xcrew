import Foundation

/// Which of a run's selected tests, MobileBuildMCP's `Target/Suite/test` selectors, its result bundle lists. A selector
/// names a target, a suite or a test: it's listed when a test the bundle lists falls under it, its names after the target
/// a run of that test's suites and function. Functions are matched without `()` and arguments, so a parameterized test's
/// argument cases count as the one function, and nested suites match from any depth, as MobileBuildMCP names a nested
/// suite's test by its innermost suite.
enum SelectedTests {
    /// The tests `list` holds, each as its target, its suites and its function's name: `[KitTests, ShapesTests,
    /// parameterised]`.
    static func paths(in list: TestList) -> [[String]] {
        func walk(_ node: [String: Any], target: String?) -> [[String]] {
            let type = node["nodeType"] as? String ?? ""
            let target = type.hasSuffix("test bundle") ? node["name"] as? String : target
            if type == "Test Case", let target, let id = node["nodeIdentifier"] as? String {
                let parts = id.split(separator: "/").map(String.init)
                return [[target] + parts.dropLast() + parts.suffix(1).map(function)]
            }
            return (node["children"] as? [[String: Any]] ?? []).flatMap { walk($0, target: target) }
        }
        return ((list.json as? [String: Any])?["testNodes"] as? [[String: Any]] ?? []).flatMap { walk($0, target: nil) }
    }

    /// The selectors in `selected` no test in `paths` falls under, in their order.
    static func unlisted(_ selected: [String], paths: [[String]]) -> [String] {
        selected.filter { selector in
            let names = selector.split(separator: "/").map { function(String($0)) }
            guard let target = names.first else { return true }
            let rest = Array(names.dropFirst())
            return !paths.contains { path in path.first == target && contains(Array(path.dropFirst()), run: rest) }
        }
    }

    /// A function's name without its `()` or argument labels: `parameterised(value:)` is `parameterised`.
    static func function(_ name: String) -> String {
        name.firstIndex(of: "(").map { String(name[..<$0]) } ?? name
    }

    /// Whether `run` appears in `names`, in order and together; an empty run is in any.
    static func contains(_ names: [String], run: [String]) -> Bool {
        guard run.count <= names.count else { return false }
        return (0...(names.count - run.count)).contains { Array(names[$0..<($0 + run.count)]) == run }
    }
}
