import Foundation

/// What a build, test or run call came to, read once from the server's own output into the shape
/// it has. Each shape matches a server's output, as the test bed's captures and the tests' own
/// fixtures (`Tests/XcrewCoreTests/Fixtures/Reports`) hold it. Output in any other shape falls back
/// to whether the server reported a tool error, so a server update degrades the summary rather than
/// breaking it.
public struct ToolOutput: Sendable {
    enum Shape: Sendable {
        /// MobileBuildMCP's JSON, which it returns beside its text in `structuredContent`; read when a
        /// result's text is that JSON, as a result Claude Code saved to a file may be.
        case mobileBuildMCPJSON(MobileBuildMCPResult)
        /// MobileBuildMCP's text, which it returns instead when one fails.
        case mobileBuildMCPText(MobileText)
        case xcodeMCPJSON(XcodeMCPResult)
        /// Anything but a JSON object from the Xcode MCP.
        case unrecognized
    }

    public let text: String
    public let server: Server
    public let isError: Bool
    let shape: Shape

    public init(text: String, server: Server, isError: Bool = false) {
        self.text = text
        self.server = server
        self.isError = isError
        shape = Self.shape(of: text, from: server)
    }

    init(_ text: MobileText, isError: Bool) {
        self.text = text.text
        server = .mobileBuildMCP
        self.isError = isError
        shape = .mobileBuildMCPText(text)
    }

    /// Every field is lenient, so decoding fails only when the text isn't a JSON object.
    static func shape(of text: String, from server: Server) -> Shape {
        let data = Data(text.utf8)
        switch server {
        case .mobileBuildMCP:
            guard let result = try? JSONDecoder().decode(MobileBuildMCPResult.self, from: data) else { return .mobileBuildMCPText(MobileText(text)) }
            return .mobileBuildMCPJSON(result)
        case .xcode:
            return (try? JSONDecoder().decode(XcodeMCPResult.self, from: data)).map(Shape.xcodeMCPJSON) ?? .unrecognized
        }
    }

    public struct Summary: Sendable, Equatable, Codable {
        /// What goes between a failed run's counts and its first failing test: `1 of 4 failed · Suite/test`.
        static let beforeFirstFailing = " · "
        /// How a failed run's counts end, before its first failing test: `1 of 4 failed`.
        static let failedCounts = " failed"

        public let ok: Bool
        public let detail: String?

        public init(ok: Bool, detail: String? = nil) {
            self.ok = ok
            self.detail = detail
        }

        /// Whether `text` is a failed run's counts, `N of M failed`, as `failing` writes them before a test's name.
        static func isFailedCounts(_ text: Substring) -> Bool {
            text.hasSuffix(failedCounts) && text.dropLast(failedCounts.count).wholeMatch(of: #/\d+ of \d+/#) != nil
        }

        /// A failed run's verdict: `1 of 4 failed`, then its first failing test when one is named.
        static func failing(_ failed: Int, of total: Int, first: String?) -> Summary {
            Summary(ok: false, detail: "\(failed) of \(total)\(failedCounts)\(first.map { beforeFirstFailing + $0 } ?? "")")
        }
    }

    /// One failing test or compile error, for the failure pane.
    public struct Failure: Sendable, Equatable, Codable {
        public let title: String
        public let message: String
        public let `where`: String?
        /// Whether it is a failing test, which a later run can pass, rather than a compile error.
        public let isTest: Bool
        /// The paths of the images a failed test attached, as many as Claude's notes list.
        public let images: [String]?
        /// How many more images it attached, and where they are, as the notes word it.
        public let moreImages: String?
        /// The test target a failing test belongs to, from the run's result bundle.
        public let target: String?

        public init(title: String, message: String, where location: String? = nil, isTest: Bool = false, images: [String]? = nil, moreImages: String? = nil, target: String? = nil) {
            self.title = title
            self.message = message
            self.where = location
            self.isTest = isTest
            self.images = images
            self.moreImages = moreImages
            self.target = target
        }

        /// An error with no place, `Failed to build workspace App with scheme App.: Tests in the target …`: what comes before
        /// its first `: ` is its title, the rest its message; all of it the title when it has none.
        init(error text: String) {
            if let split = text.range(of: ": "), split.lowerBound > text.startIndex {
                self.init(title: String(text[..<split.lowerBound]), message: String(text[split.upperBound...]))
            } else {
                self.init(title: text, message: "")
            }
        }

        /// This failure, its empty message and missing place filled in from `other`, a listing of the same test.
        func filling(from other: Failure) -> Failure {
            Failure(title: title, message: message.isEmpty ? other.message : message, where: self.where ?? other.where, isTest: isTest, images: images, moreImages: moreImages, target: target)
        }
    }

    /// Keeps the summary to one line.
    static let maxDetail = 100
    static let testsDidNotRun = "build failed, tests didn't run"
    /// A test run whose counts are all 0 reports SUCCEEDED; it's usually a filter that matched nothing.
    static let noTestsRan = "no tests ran"

    public var summary: Summary {
        guard let found = foundSummary else { return Summary(ok: !isError) }
        return Summary(ok: found.ok, detail: found.detail.map(Self.shorten))
    }

    /// Whether the text holds nothing in its server's own forms: no JSON shape it uses, and from MobileBuildMCP not one
    /// line of the kinds it writes. A call moved to the background answers with such a text, Claude Code's and not the
    /// server's; a result in any of the server's forms, passing or failing, is never one.
    var isNotTheServers: Bool {
        switch shape {
        case .mobileBuildMCPJSON, .xcodeMCPJSON: false
        case let .mobileBuildMCPText(text): !text.hasServersLine
        case .unrecognized: true
        }
    }

    /// Whether the Xcode MCP's run built and then launched nothing.
    var launchFailedAfterBuild: Bool {
        if case let .xcodeMCPJSON(result) = shape { result.launchFailedAfterBuild } else { false }
    }

    /// The outcome the result itself says, in the shape its server gives one; nil when it says none.
    var foundSummary: Summary? {
        switch shape {
        case let .mobileBuildMCPJSON(result): result.summary
        case let .xcodeMCPJSON(result): result.summary
        case let .mobileBuildMCPText(text): text.summary
        case .unrecognized: nil
        }
    }

    /// How long the server says the run took, in milliseconds, which leaves out the hooks and
    /// permission prompts around the call: MobileBuildMCP's `durationMs` or its `(⏱️ 12.3s)`, the
    /// Xcode MCP's `elapsedTime`. The Xcode MCP's test runs report none.
    public var reportedDuration: Int? {
        switch shape {
        case let .mobileBuildMCPJSON(result): result.durationMs
        case let .xcodeMCPJSON(result): result.durationMs
        case let .mobileBuildMCPText(text): text.durationMs
        case .unrecognized: nil
        }
    }

    /// How many tests the run's filter selected, when MobileBuildMCP lists them: it does only for a filter, and for every
    /// outcome (docs/findings.md, *Discovered tests*).
    var discovered: Int? {
        switch shape {
        case let .mobileBuildMCPJSON(result): result.data?.tests?.discovered?.total
        case let .mobileBuildMCPText(text): text.discovered
        case .xcodeMCPJSON, .unrecognized: nil
        }
    }

    /// How many tests a test run ran, from either server's counts.
    public var testTotal: Int? {
        switch shape {
        case let .mobileBuildMCPJSON(result): result.testTotal
        case let .xcodeMCPJSON(result): result.testTotal
        case let .mobileBuildMCPText(text): text.counts?.sum
        case .unrecognized: nil
        }
    }

    /// The tests the Xcode MCP's results give as passed; MobileBuildMCP's are read from its result bundle.
    var passedTests: [PassedTest]? {
        if case let .xcodeMCPJSON(result) = shape { result.passedTests } else { nil }
    }

    /// Every failure a run reported, from each shape `summary` reads; none for a passing run.
    public var failures: [Failure] {
        switch shape {
        case let .xcodeMCPJSON(result): result.failures
        case let .mobileBuildMCPText(text): text.failures
        case .mobileBuildMCPJSON, .unrecognized: []
        }
    }

    /// A compiler warning and, when the server names them, the file and line it fires at.
    struct Warning: Sendable, Hashable {
        let message: String
        let path: String?
        let line: Int?
    }

    /// Each distinct warning in either server's build or test result: one listed again at the same place is one.
    var warnings: [Warning] {
        let listed = switch shape {
        case let .xcodeMCPJSON(result): result.warnings
        case let .mobileBuildMCPText(text): Self.placed(text.warnings)
        case let .mobileBuildMCPJSON(result): Self.placed(Self.listed(result.data?.diagnostics?.warnings ?? []))
        case .unrecognized: [Warning]()
        }
        var seen = Set<Warning>()
        return listed.filter { seen.insert($0).inserted }
    }

    /// MobileBuildMCP's JSON warnings, each place read from its `/path:line`.
    static func listed(_ warnings: [MobileBuildMCPResult.Warning]) -> [RepeatedWarnings.Warning] {
        warnings.map { RepeatedWarnings.Warning(message: $0.message, location: $0.location.map(RepeatedWarnings.Location.init)) }
    }

    /// Each warning with its file and line, where it has them.
    static func placed(_ warnings: [RepeatedWarnings.Warning]) -> [Warning] {
        warnings.map { Warning(message: $0.message, path: $0.location?.path, line: $0.location?.line.flatMap { Int($0) }) }
    }

    /// Each error a failed build or test run reported.
    var reportedErrors: [ReportedError] {
        switch shape {
        case let .mobileBuildMCPText(text): text.reportedErrors
        case let .xcodeMCPJSON(result):
            result.realErrors.map { error in
                ReportedError(message: error.message ?? "", path: error.filePath, line: error.lineNumber.flatMap { Int($0.text) })
            }
        case .mobileBuildMCPJSON, .unrecognized: []
        }
    }

    /// The build log MobileBuildMCP names, in a run's text or among a passing run's JSON artifacts, with `~` read as `home`.
    func buildLog(home: String) -> String? {
        let named = if case let .mobileBuildMCPJSON(result) = shape { result.data?.artifacts?.buildLogPath } else { mobileText?.buildLog }
        return named.map { Self.expandingHome($0, home: home) }
    }

    /// A path MobileBuildMCP writes with `~` for the home folder, made absolute.
    static func expandingHome(_ path: String, home: String) -> String {
        path.hasPrefix("~") ? home + path.dropFirst() : path
    }

    /// MobileBuildMCP's text, when the output is in that shape.
    var mobileText: MobileText? {
        if case let .mobileBuildMCPText(text) = shape { return text }
        return nil
    }

    /// The run's `.xcresult`, as MobileBuildMCP writes it: from a passing run's JSON, or the
    /// workspace folder and bundle path a failing run's text lists.
    var xcresultPath: String? {
        switch shape {
        case let .mobileBuildMCPJSON(result): result.data?.artifacts?.xcresultPath
        case let .mobileBuildMCPText(text): text.resultBundle
        case .xcodeMCPJSON, .unrecognized: nil
        }
    }

    /// A MobileBuildMCP test result without its per-test list and its warning list, which are nearly all of a large run's
    /// result (127 of 130 KB for 959 tests; 118 of 120 KB for 354 warnings, a field report's): the summary, counts,
    /// errors, failures and artifacts stay, and what's left out is pointed to in `savedPath`; the notes name the warnings
    /// in lines the branch changed. Nil for anything else, or with nothing to leave out.
    public func compactTestResult(savedPath: String) -> String? {
        guard case let .mobileBuildMCPJSON(result) = shape, result.schema == MobileBuildMCPResult.testResultSchema else { return nil }
        return editingData { data in
            var edited = false
            if data["testCases"] is [Any] {
                // No count of its own: the list can be one short of the summary's counts, which come from the result bundle.
                data["testCases"] = "per-test list left out to keep this result short; the counts above are complete, and the full result is in \(savedPath)"
                edited = true
            }
            // Warnings already cut to those in changed lines stay: those are Claude's to fix.
            if var diagnostics = data["diagnostics"] as? [String: Any], diagnostics["warningsLeftOut"] == nil, let warnings = diagnostics["warnings"] as? [[String: Any]], !warnings.isEmpty {
                // A warning collapsed with its repeats counts each.
                let count = warnings.map { $0["count"] as? Int ?? 1 }.reduce(0, +)
                diagnostics["warnings"] = "\(count) \(count == 1 ? "warning" : "warnings") left out to keep this result short; the full result is in \(savedPath)"
                data["diagnostics"] = diagnostics
                edited = true
            }
            return edited
        }
    }

    /// The result with only the warnings `keep` holds listed, and the rest counted in one line that names where the full
    /// list is; nil when it leaves none out.
    func keepingWarnings(_ keep: Set<Warning>, pointer: String) -> ToolOutput? {
        let kept = { (warning: RepeatedWarnings.Warning) in Self.placed([warning]).first.map(keep.contains) ?? false }
        switch shape {
        case let .mobileBuildMCPText(text):
            return text.keepingWarnings(kept) { "(\(Self.leftOut($0, cut: $1, pointer: pointer)))" }.map { ToolOutput($0, isError: isError) }
        case let .mobileBuildMCPJSON(result):
            guard let warnings = result.data?.diagnostics?.warnings else { return nil }
            let listed = Self.listed(warnings)
            return editingData { data in
                guard var diagnostics = data["diagnostics"] as? [String: Any], let entries = diagnostics["warnings"] as? [[String: Any]], entries.count == listed.count else { return false }
                let staying = zip(entries, listed).filter { kept($0.1) }.map(\.0)
                guard staying.count < entries.count else { return false }
                diagnostics["warnings"] = staying
                diagnostics["warningsLeftOut"] = Self.leftOut(entries.count - staying.count, pointer: pointer)
                data["diagnostics"] = diagnostics
                return true
            }.map { ToolOutput(text: $0, server: server, isError: isError) }
        case .xcodeMCPJSON, .unrecognized:
            return nil
        }
    }

    /// What a result says in place of the warnings it leaves out: `count` read and outside the lines the branch changed,
    /// and `cut` that a cut inside its list took unread.
    static func leftOut(_ count: Int, cut: Int = 0, pointer: String) -> String {
        let outside = "\(count) \(count == 1 ? "warning" : "warnings") outside the lines this branch changed"
        let what = switch (count, cut) {
        case (_, 0): outside
        case (0, _): "\(cut) \(cut == 1 ? "warning" : "warnings") cut from this result"
        default: "\(outside) and \(cut) more cut from this result"
        }
        return what + " left out; the full list is in \(pointer)"
    }

    /// The output with each repeated warning listed once, with its count and every place; nil when none repeats.
    func collapsingWarnings() -> ToolOutput? {
        switch shape {
        case let .mobileBuildMCPText(text):
            return text.collapsingWarnings().map { ToolOutput($0, isError: isError) }
        case let .mobileBuildMCPJSON(result):
            guard let warnings = result.data?.diagnostics?.warnings,
                  let groups = RepeatedWarnings.grouped(Self.listed(warnings))
            else { return nil }
            return editingData { data in
                guard var diagnostics = data["diagnostics"] as? [String: Any], let listed = diagnostics["warnings"] as? [[String: Any]], listed.count == warnings.count else { return false }
                let first = Dictionary(zip(warnings.map(\.message), listed)) { first, _ in first }
                diagnostics["warnings"] = groups.map { group in
                    var warning = first[group.message] ?? [:]
                    guard group.count > 1 else { return warning }
                    warning["count"] = group.count
                    warning["location"] = group.locations.isEmpty ? nil : RepeatedWarnings.locations(group.locations)
                    return warning
                }
                data["diagnostics"] = diagnostics
                return true
            }.map { ToolOutput(text: $0, server: server, isError: isError) }
        case .xcodeMCPJSON, .unrecognized:
            return nil
        }
    }

    /// The JSON with `edit` made to its `data` and everything else written back as it came, which editing
    /// the object rather than the model keeps; nil when `edit` makes none.
    private func editingData(_ edit: (inout [String: Any]) -> Bool) -> String? {
        guard var json = ResultBundle.parse(text) as? [String: Any], var data = json["data"] as? [String: Any], edit(&data) else { return nil }
        json["data"] = data
        guard let encoded = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return String(decoding: encoded, as: UTF8.self)
    }

    /// The tests a MobileBuildMCP JSON result's selection resolved to, `Target/Suite/test`; none without one.
    var selectedTests: [String] {
        if case let .mobileBuildMCPJSON(result) = shape { result.data?.tests?.selected ?? [] } else { [] }
    }

    /// A MobileBuildMCP JSON test result with its passed test cases counted, where `pointer`, its result bundle or its
    /// build log, holds every test, and its selection counted against the result bundle's test list, which names each
    /// selected test as the selection does: `unlisted` is the selected tests it doesn't list. Nil for anything else, or
    /// with nothing to count.
    func compactingTests(pointer: String?, unlisted: [String]?) -> String? {
        guard case let .mobileBuildMCPJSON(result) = shape, result.schema == MobileBuildMCPResult.testResultSchema else { return nil }
        return editingData { data in
            let counted = pointer.map { Self.countingPassedTests(in: &data, pointer: $0) } ?? false
            let selection = unlisted.map { Self.countingSelection(in: &data, unlisted: $0) } ?? false
            return counted || selection
        }
    }

    /// `testCases` without its passed entries, counted in `testCasesLeftOut`; the failed and skipped ones, and any of a
    /// status MobileBuildMCP doesn't write (docs/findings.md, *A call moved to the background*), stay. False with none
    /// passed.
    static func countingPassedTests(in data: inout [String: Any], pointer: String) -> Bool {
        guard let cases = data["testCases"] as? [[String: Any]] else { return false }
        let kept = cases.filter { $0["status"] as? String != "passed" }
        let passed = cases.count - kept.count
        guard passed > 0 else { return false }
        data["testCases"] = kept.isEmpty ? nil : kept
        data["testCasesLeftOut"] = "\(Self.tests(passed, "passed")) left out; the counts above are complete, and every test is in \(pointer)"
        return true
    }

    /// `tests.selected` counted, with the selected tests the result bundle doesn't list, `unlisted`, named in
    /// `selectedNotInBundle`. False with no selection.
    static func countingSelection(in data: inout [String: Any], unlisted: [String]) -> Bool {
        guard var tests = data["tests"] as? [String: Any], let selected = tests["selected"] as? [String], !selected.isEmpty else { return false }
        let count = Self.tests(selected.count) + " selected"
        if unlisted.isEmpty {
            tests["selected"] = count + ", each one in the result bundle"
        } else {
            tests["selected"] = count + "; the result bundle doesn't list the ones under selectedNotInBundle"
            tests["selectedNotInBundle"] = unlisted
        }
        data["tests"] = tests
        return true
    }

    /// `count` tests, `kind` before the noun: "1 passed test", "3 tests".
    static func tests(_ count: Int, _ kind: String? = nil) -> String {
        ([String(count)] + [kind].compactMap(\.self) + [count == 1 ? "test" : "tests"]).joined(separator: " ")
    }

    /// A failing test run's text without the passing tests it lists, which it counts instead.
    public var compactTestText: String? { mobileText?.compacted()?.text }

    static func milliseconds(_ seconds: Double) -> Int {
        Int((seconds * 1000).rounded())
    }

    static func basename(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? path
    }

    static func shorten(_ text: String) -> String {
        text.count > maxDetail ? "\(text.prefix(maxDetail - 1))…" : text
    }
}
