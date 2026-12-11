import Foundation

/// MobileBuildMCP's text, which Claude Code hands the mod for a build or test run whether it passed or failed, its JSON
/// going only in `structuredContent` (docs/findings.md, *MobileBuildMCP's CLI and its MCP results*), read once into lines
/// that each know their shape. Annotating and compacting edit these lines; `text`
/// writes them back out unchanged where nothing edited them.
struct MobileText: Sendable {
    /// A `✗` entry: a failing test, or a compile error.
    struct Entry: Sendable {
        let text: String
        /// The test and its message, when the entry is a failing test's.
        let failing: (test: TestID, message: String)?

        var isExcerpt: Bool { MobileBuildMCPLine.isExcerpt(text) }
    }

    enum Kind: Sendable {
        case entry(Entry)
        case location(path: String, line: String)
        /// `⚠ <message>`, a compiler warning, with the spaces before it.
        case warning(indent: String, message: String)
        case heading(MobileBuildMCPLine.Heading)
        /// A skipped test's line, naming the test when it has the usual shape.
        case skipped(TestID?)
        /// The `skipped: <reason>` line Xcrew adds under a skipped test.
        case skipReason
        /// A passing test's line, or a repeated test's that counts its runs, which nothing else says.
        case passed(countsRuns: Bool)
        case summary
        /// The coverage runtime's failure to write its profile, which is no error of the run's.
        case coverageRuntime
        case other
    }

    struct Line: Sendable {
        let text: String
        let kind: Kind

        init(_ text: String) {
            self.text = text
            if let entry = MobileBuildMCPLine.entry(text), MobileBuildMCPLine.isCoverageRuntime(entry) {
                kind = .coverageRuntime
            } else if let entry = MobileBuildMCPLine.entry(text) {
                kind = .entry(Entry(text: entry, failing: MobileBuildMCPLine.test(in: entry)))
            } else if let location = MobileBuildMCPLine.location(text) {
                kind = .location(path: location.path, line: location.line)
            } else if let heading = MobileBuildMCPLine.heading(text) {
                kind = .heading(heading)
            } else if MobileBuildMCPLine.isSummary(text) {
                kind = .summary
            } else if MobileBuildMCPLine.isSkipped(text) {
                kind = .skipped(MobileBuildMCPLine.skipped(text))
            } else if MobileBuildMCPLine.isSkipReason(text) {
                kind = .skipReason
            } else if MobileBuildMCPLine.isPassed(text) {
                kind = .passed(countsRuns: MobileBuildMCPLine.countsRuns(text))
            } else if let warning = MobileBuildMCPLine.warning(text) {
                kind = .warning(indent: warning.indent, message: warning.message)
            } else {
                kind = .other
            }
        }

        var entry: Entry? {
            if case let .entry(entry) = kind { return entry }
            return nil
        }

        var failing: (test: TestID, message: String)? { entry?.failing }

        var location: (path: String, line: String)? {
            if case let .location(path, line) = kind { return (path, line) }
            return nil
        }

        var warning: (indent: String, message: String)? {
            if case let .warning(indent, message) = kind { return (indent, message) }
            return nil
        }

        var isSummary: Bool {
            if case .summary = kind { return true }
            return false
        }

        var isPassed: Bool {
            if case .passed = kind { return true }
            return false
        }

        func isHeading(_ heading: MobileBuildMCPLine.Heading) -> Bool {
            if case .heading(heading) = kind { return true }
            return false
        }

        var isBlank: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }

        var isCoverageRuntime: Bool {
            if case .coverageRuntime = kind { return true }
            return false
        }
    }

    var lines: [Line]

    init(_ text: String) {
        lines = text.components(separatedBy: "\n").map(Line.init)
    }

    init(lines: [Line]) {
        self.lines = lines
    }

    var text: String { lines.map(\.text).joined(separator: "\n") }

    /// The text's first line that isn't blank: MobileBuildMCP's MCP results open with a blank line (docs/findings.md).
    var header: Line? { lines.first { !$0.isBlank } }

    /// A test run's text, as opposed to a build's.
    var isTestRun: Bool { header.map { MobileBuildMCPLine.isTestRunHeader($0.text) } == true }

    /// The location on the line after `index`, if that line is one.
    func location(after index: Int) -> (path: String, line: String)? {
        index + 1 < lines.count ? lines[index + 1].location : nil
    }

    /// How many warnings the run had: its Warnings heading's count, which a text cut inside its list still gives, else
    /// the warnings it lists.
    var warningCount: Int {
        max(lines.lazy.compactMap { MobileBuildMCPLine.warningsCount(in: $0.text) }.first ?? 0, warnings.count)
    }

    /// Each compiler warning, once for each place it fires, with that place when the next line gives one.
    var warnings: [RepeatedWarnings.Warning] {
        lines.indices.compactMap { index in
            lines[index].warning.map { RepeatedWarnings.Warning(message: $0.message, location: location(after: index).map { RepeatedWarnings.Location(path: $0.path, line: $0.line) }) }
        }
    }

    // MARK: Reading

    /// The run's summary line, `✅ 1 test passed, 0 failed, 0 skipped` or `❌ 2 tests failed, 1 passed, 1 skipped`.
    var summaryLine: Line? { lines.first(where: \.isSummary) }

    /// The run's counts, from its summary line.
    var counts: TestCounts? {
        summaryLine.flatMap { MobileBuildMCPLine.counts(in: $0.text) }
    }

    /// How many tests the summary line counts as skipped.
    var skippedCount: Int { counts?.skipped ?? 0 }

    /// The run's `(⏱️ 12.3s)`, in milliseconds.
    var durationMs: Int? {
        lines.lazy.compactMap { MobileBuildMCPLine.duration(in: $0.text) }.first.map(ToolOutput.milliseconds)
    }

    /// How many tests the run's filter selected, when MobileBuildMCP lists them.
    var discovered: Int? {
        lines.lazy.compactMap { MobileBuildMCPLine.discovered($0.text) }.first
    }

    /// The `.xcresult` path the text lists: the workspace folder, then the bundle under it.
    var resultBundle: String? {
        guard let folder = workspaceFolder, let bundle = lines.lazy.compactMap({ MobileBuildMCPLine.resultBundle($0.text) }).first else { return nil }
        return folder + bundle
    }

    /// The run's workspace folder, which the artifacts the text lists below it are under.
    var workspaceFolder: String? {
        lines.lazy.compactMap { MobileBuildMCPLine.workspaceFolder($0.text) }.first
    }

    /// The build log the text lists: by itself, or under the workspace folder.
    var buildLog: String? {
        guard let log = lines.lazy.compactMap({ MobileBuildMCPLine.buildLog($0.text) }).first else { return nil }
        if log.hasPrefix("/") || log.hasPrefix("~") { return log }
        return workspaceFolder.map { $0 + log }
    }

    /// Each error, with the file it names and the lines that go on from it. A failing test's starts with its name.
    var reportedErrors: [ReportedError] {
        lines.indices.compactMap { index in
            guard let entry = lines[index].entry, !entry.isExcerpt else { return nil }
            let location = location(after: index)
            var detail: [String] = []
            var next = index + (location == nil ? 1 : 2)
            while next < lines.count, case .other = lines[next].kind, !lines[next].isBlank {
                detail.append(lines[next].text.trimmingCharacters(in: .whitespaces))
                next += 1
            }
            return ReportedError(message: entry.text, detail: detail, path: location?.path, line: location.flatMap { Int($0.line.prefix { $0.isNumber }) })
        }
    }

    /// Whether any line is one of the kinds MobileBuildMCP writes.
    var hasServersLine: Bool {
        lines.contains { line in
            if case .other = line.kind { return false }
            return true
        }
    }

    /// A test run that says it succeeded and counts no test, `✅ Test succeeded.`: MobileBuildMCP writes it when no test ran
    /// and when it couldn't count them alike, so the result bundle says which (docs/findings.md, *Test reports from the two
    /// servers*).
    var isUncountedSuccess: Bool {
        isTestRun && summaryLine == nil && lines.contains { MobileBuildMCPLine.isUncountedSuccess($0.text) }
    }

    var summary: ToolOutput.Summary? {
        if let line = summaryLine, let counts = MobileBuildMCPLine.counts(in: line.text) {
            return counts.summary(succeeded: line.text.hasPrefix("✅"), failing: lines.lazy.compactMap(\.failing).first?.test.shown)
        }
        if isTestRun, lines.contains(where: { MobileBuildMCPLine.isTestRunFailure($0.text) }) { return ToolOutput.Summary(ok: false, detail: ToolOutput.testsDidNotRun) }
        if lines.contains(where: { MobileBuildMCPLine.isBuildFailure($0.text) }) {
            // The first error MobileBuildMCP gives a location for.
            let first = lines.indices.lazy.compactMap { index in
                lines[index].entry.flatMap { entry in location(after: index).map { (entry, $0) } }
            }.first
            guard let (entry, location) = first else { return ToolOutput.Summary(ok: false) }
            return ToolOutput.Summary(ok: false, detail: "\(ToolOutput.basename(location.path)):\(location.line) \(entry.text)")
        }
        return nil
    }

    /// With one crashed test, its own Swift runtime error, with its place: the one the xctest process printed, which the
    /// run lists once behind the xctest log's prefix and once plainly. A runtime error stops the test before XCTest
    /// records a message, so its crash note carries it. Another runtime error, from another process or place, isn't it.
    var crashedTestsError: String? {
        let crashed = Set(lines.compactMap(\.failing).filter { FailureNotes.isCrash($0.message) }.map(\.test))
        guard crashed.count == 1 else { return nil }
        return lines.lazy.compactMap(\.entry).filter { $0.failing == nil }.compactMap { MobileBuildMCPLine.xctestRuntimeError($0.text) }.first
    }

    /// `✗ Suite / test: message` or `✗ message`, each maybe followed by its `/path:line`. The crashed test's own runtime
    /// error, in either of its spellings, is its crash note's, not a failure of its own; any other error stays.
    var failures: [ToolOutput.Failure] {
        var failures: [ToolOutput.Failure] = []
        var seen: Set<TestID> = []
        let crashedTestsError = crashedTestsError
        for (index, line) in lines.enumerated() {
            guard let entry = line.entry, !entry.isExcerpt else { continue }
            if let crashedTestsError, entry.failing == nil, MobileBuildMCPLine.placedRuntimeError(entry.text) == crashedTestsError { continue }
            let location = location(after: index).map { "\(ToolOutput.basename($0.path)):\($0.line)" }
            if let failing = entry.failing {
                // It lists a failing test twice, once with its location; the first is kept.
                guard seen.insert(failing.test).inserted else { continue }
                let message = MobileBuildMCPLine.withoutFailedPrefix(failing.message)
                failures.append(ToolOutput.Failure(title: failing.test.shown, message: message, where: location, isTest: true))
            } else if let location {
                failures.append(ToolOutput.Failure(title: location, message: entry.text))
            } else {
                failures.append(ToolOutput.Failure(error: entry.text))
            }
        }
        return failures
    }

    // MARK: Editing

    /// With `showTestTiming` on, a test run lists every passing test under `Test Results:`. This keeps the failures,
    /// the skipped tests' lines, the failing tests' when no Test Failures section lists them, a repeated test's line
    /// counting its runs, which nothing else says, and the summary. It counts the other passing tests when the count's
    /// sentence, with any heading it restores, is shorter than the lines it replaces, in UTF-16 units as Claude Code
    /// measures a result: a rule that needs no chosen size, since the run's result bundle lists them all. Failing
    /// tests' lines dropped beside them, listed in full elsewhere, aren't weighed. Nil when the count is no shorter,
    /// when the summary leaves none to count (as when the only other line is an expected failure's, which it doesn't
    /// count as passed), or when the text is another shape.
    func compacted() -> MobileText? {
        guard header.map({ MobileBuildMCPLine.isTestHeader($0.text) }) == true, let start = testResultsStart ?? cutListStart else { return nil }
        let headingWasCut = testResultsStart == nil
        // The list runs to the summary line, or to the Test Failures xcrew writes back below it when Claude Code cut the
        // section above; a blank line inside it is where Claude Code cut a long one.
        let summary = lines.indices.first { $0 > start && (lines[$0].isSummary || lines[$0].isHeading(.testFailures)) }
        var end = summary ?? start + 1
        if summary == nil { while end < lines.count, !lines[end].isBlank { end += 1 } }
        while end > start + 1, lines[end - 1].isBlank { end -= 1 }
        let section = lines[(start + 1)..<end]
        let passing = section.compactMap { line -> Bool? in
            if case let .passed(countsRuns) = line.kind { return countsRuns }
            return nil
        }
        let runsCounted = passing.filter { $0 }.count
        guard passing.count > runsCounted else { return nil }
        // The summary's count, since Claude Code may already have cut the middle of a long list.
        let passed = (counts?.passed ?? passing.count) - runsCounted
        guard passed > 0 else { return nil }
        // Failing tests are listed in full under Test Failures, while this list's ❌ lines come from the
        // parallel runners' log and can miss some, so only skipped tests (⏭️) keep their lines here.
        let failuresAt = lines.firstIndex { $0.isHeading(.testFailures) }
        let keeps = { (line: Line) in
            switch line.kind {
            case .skipped, .skipReason: true
            case let .passed(countsRuns): countsRuns
            default: failuresAt == nil && MobileBuildMCPLine.isFailed(line.text)
            }
        }
        let kept = section.filter(keeps)
        let whereFailures = failuresAt.map { "; failing tests are listed in full \($0 < start ? "above" : "below"))" } ?? ")"
        let them = passed == 1 ? "it" : "them"
        let note = "  (\(Space.counted(passed, "passing test")) left out: the run's result bundle lists \(them)" + whereFailures
        let heading = headingWasCut ? [Line(""), Line("Test Results:")] : []
        let units = { (lines: [Line]) in lines.reduce(0) { $0 + $1.text.utf16.count + 1 } }
        let replaced = section.filter { !keeps($0) && !MobileBuildMCPLine.isFailed($0.text) }
        guard units(heading + [Line(note)]) < units(replaced) else { return nil }
        return MobileText(lines: Array(lines[...start]) + heading + [Line(note)] + kept + Array(lines[end...]))
    }

    /// A Test Failures section for failures the text doesn't list, as a repeated run's, before its Test Results or its
    /// summary, each in MobileBuildMCP's shape: `✗ Suite / test(): message`, then its place. Nil when the text lists its
    /// failures already, or has neither place to put them.
    /// It shapes only the text Claude reads: the report takes the failures from the bundle itself.
    func addingFailures(_ failures: [FailureLine]) -> MobileText? {
        guard !lines.contains(where: { $0.isHeading(.testFailures) }) else { return nil }
        return adding(unlisted: failures)
    }

    /// The text with a line under Test Failures for each of `failures`, failed tests the result bundle records that the
    /// text doesn't list, in MobileBuildMCP's shape: `✗ Suite / test(): message`, then its place; the section's count
    /// raised, or the section added before Test Results or the summary when the text has none. Nil when there's nothing
    /// to add, or nowhere to add it.
    func adding(unlisted failures: [FailureLine]) -> MobileText? {
        guard !failures.isEmpty else { return nil }
        let listed = failures.flatMap(Self.entry)
        guard let heading = lines.firstIndex(where: { $0.isHeading(.testFailures) }) else {
            guard let at = testResultsStart ?? lines.firstIndex(where: \.isSummary) else { return nil }
            return MobileText(lines: Array(lines[..<at]) + [Line("Test Failures (\(failures.count)):"), Line("")] + listed + Array(lines[at...]))
        }
        let ending = failuresEnd(after: heading)
        return MobileText(lines: Array(lines[..<heading]) + [Self.counting(lines[heading], by: failures.count)] + Array(lines[(heading + 1)..<ending]) + listed + Array(lines[ending...]))
    }

    /// A Test Failures heading with its count moved by `change`; as it is when it holds no count.
    static func counting(_ heading: Line, by change: Int) -> Line {
        guard let count = MobileBuildMCPLine.failureCount(in: heading.text) else { return heading }
        var counted = heading.text
        counted.replaceSubrange(count.range, with: "Test Failures (\(count.count + change)):")
        return Line(counted)
    }

    /// A failed test as its entry under Test Failures names it: its test, its message and its place.
    typealias FailureLine = (test: TestID, message: String, place: String?)

    /// Where the Test Failures section that starts at `heading` ends: the next heading or the summary, else the text's end.
    func failuresEnd(after heading: Int) -> Int {
        lines[(heading + 1)...].firstIndex { if case .heading = $0.kind { true } else { $0.isSummary } } ?? lines.endIndex
    }

    /// A failure's entry under Test Failures: its `✗` line and the lines below it, its place and those `entryIndent`
    /// indents, as `body`, and with the blank line that ends it, as `whole`.
    typealias FailureEntry = (body: Range<Int>, whole: Range<Int>, failing: (test: TestID, message: String))

    /// The entries of the Test Failures section headed at `heading`.
    func failureEntries(after heading: Int) -> [FailureEntry] {
        let ending = failuresEnd(after: heading)
        var entries: [FailureEntry] = []
        var index = heading + 1
        while index < ending {
            guard let failing = lines[index].failing else { index += 1; continue }
            var end = index + 1
            while end < ending, lines[end].failing == nil, !lines[end].isBlank, lines[end].location != nil || lines[end].text.hasPrefix(Self.entryIndent) { end += 1 }
            let whole = end < ending && lines[end].isBlank ? index..<(end + 1) : index..<end
            entries.append((index..<end, whole, failing))
            index = whole.upperBound
        }
        return entries
    }

    /// The text with `name`'s first entries under Test Failures replaced, in their places, by `failures`, one each, in
    /// MobileBuildMCP's shape; failures beyond its entries follow its last, the section's count raised by them, and its
    /// entries beyond the failures stay. With the text, how many of `name`'s entries stay; nil when the section lists
    /// none.
    func replacing(_ name: TestID, with failures: [FailureLine]) -> (text: MobileText, left: Int)? {
        guard !failures.isEmpty, let heading = lines.firstIndex(where: { $0.isHeading(.testFailures) }) else { return nil }
        let entries = failureEntries(after: heading).filter { $0.failing.test == name }.map(\.whole)
        guard !entries.isEmpty else { return nil }
        var replaced = lines
        for (offset, entry) in entries.enumerated().reversed() where offset < failures.count {
            let added = offset == entries.count - 1 ? failures[offset...] : failures[offset...offset]
            replaced.replaceSubrange(entry, with: added.flatMap(Self.entry))
        }
        replaced[heading] = Self.counting(lines[heading], by: max(failures.count - entries.count, 0))
        return (MobileText(lines: replaced), max(entries.count - failures.count, 0))
    }

    /// The text with each test Test Failures lists under a name other than the bundle's, as a Swift Testing test under its
    /// display name, named as the bundle's id `id` gives for the name. Its entries under more than one name, as from the
    /// bundle and from the log, are one: the first one's message, then every line below any of them, and another's message
    /// where it differs, each once, before the first's place; the section's count lowered by those folded in. A name the id
    /// ends with, as a nested suite's `Inner / fails()`, stays; a `System Failures` entry, whose name is its process's, and
    /// an entry whose id is its process's crash case, which names no test, stay; a test's own failure and its crash stay
    /// apart, and a test listed twice under one name, as a repeated run's, is left as it is. Nil when nothing changes.
    func folding(by id: (TestID) -> TestID?) -> MobileText? {
        guard let heading = lines.firstIndex(where: { $0.isHeading(.testFailures) }) else { return nil }
        let keyed = failureEntries(after: heading).compactMap { entry -> (key: FailureNotes.FailedLine, entry: FailureEntry)? in
            guard lines[entry.body.lowerBound].entry?.text.hasPrefix("System Failures / ") != true, let found = id(entry.failing.test),
                  !MobileBuildMCPLine.isProcessCrash(found.suite), !MobileBuildMCPLine.isProcessCrash(found.name) else { return nil }
            return (FailureNotes.FailedLine(test: found, isCrash: FailureNotes.isCrash(entry.failing.message)), entry)
        }
        let groups = Dictionary(grouping: keyed, by: \.key).values.filter { group in
            Set(group.map(\.entry.failing.test)).count == group.count && (group.count > 1 || !Self.names(group[0].key.test, endingWith: group[0].entry.failing.test))
        }
        guard !groups.isEmpty else { return nil }
        var edits: [(range: Range<Int>, lines: [Line])] = []
        for group in groups {
            let (first, rest) = (group[0].entry, group.dropFirst().map(\.entry))
            var below = Array(lines[first.body.dropFirst()])
            var seen = Set(below.map { $0.text.trimmingCharacters(in: .whitespaces) } + [first.failing.message])
            let added = rest.flatMap { other in [Line(Self.entryIndent + other.failing.message)] + lines[other.body.dropFirst()] }
                .filter { seen.insert($0.text.trimmingCharacters(in: .whitespaces)).inserted }
            below.insert(contentsOf: added, at: below.last.map(Self.isPlace) == true ? below.count - 1 : below.count)
            edits.append((first.body, [Self.title(group[0].key.test, first.failing.message)] + below))
            edits += rest.map { ($0.whole, []) }
        }
        var replaced = lines
        for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) { replaced.replaceSubrange(edit.range, with: edit.lines) }
        replaced[heading] = Self.counting(lines[heading], by: -groups.reduce(0) { $0 + $1.count - 1 })
        return MobileText(lines: replaced)
    }

    /// Whether `test`, a name the text gives, is the end of the bundle's `id`, as a nested suite's `Inner/fails` is of
    /// `Outer/Inner/fails`, or a top-level test the text files under `(Unknown Suite)`.
    static func names(_ id: TestID, endingWith test: TestID) -> Bool {
        id.shown == test.shown || id.shown.hasSuffix("/\(test.shown)") || (test.suite == TestID.unknownSuite && id.suite.isEmpty && id.name == test.name)
    }

    /// Whether a line below a failure's `✗` line is its place: a path with its line, or a file alone, `File.swift:12`.
    private static func isPlace(_ line: Line) -> Bool {
        line.location != nil || line.text.trimmingCharacters(in: .whitespaces).wholeMatch(of: /[^\s\/]+\.\w+:\d+/) != nil
    }

    /// A failure's `✗` line, as MobileBuildMCP writes one: `✗ Suite / test(): message`.
    static func title(_ test: TestID, _ message: String) -> Line {
        Line("  ✗ \(test.suite.isEmpty ? TestID.unknownSuite : test.suite) / \(test.function): \(message)")
    }

    /// How MobileBuildMCP indents the lines below a failure's `✗` line, its place among them.
    static let entryIndent = "    "

    /// A failure's entry under Test Failures, as MobileBuildMCP writes one: `✗ Suite / test(): message`, its place, and
    /// the blank line that ends it.
    static func entry(_ failure: FailureLine) -> [Line] {
        [title(failure.test, failure.message)] + (failure.place.map { [Line(entryIndent + $0)] } ?? []) + [Line("")]
    }

    /// Where the Test Results section starts, nil when the text has none.
    var testResultsStart: Int? { lines.firstIndex(where: { $0.isHeading(.testResults) }) }

    /// Where Claude Code cut a long result, `... [N characters truncated] ...`, when the cut took the Test Results
    /// heading: passing tests follow it before the summary. Nil for any other cut.
    var cutListStart: Int? {
        guard let cut = lines.firstIndex(where: { $0.text.hasPrefix("... [") && $0.text.hasSuffix(" characters truncated] ...") }) else { return nil }
        let after = lines[(cut + 1)...].prefix { !$0.isSummary && !$0.isHeading(.testFailures) }
        return after.contains(where: \.isPassed) ? cut : nil
    }

    /// With `showTestTiming`, a repeated run's Test Results list each test once for each of its runs: this lists each test
    /// once, a repeated one with its runs counted, as `✅ Suite/test(): passed 5 of 5 runs`. Nil when nothing repeats.
    /// It shapes only the text Claude reads: the report counts the runs from the bundle itself.
    func listingRunsOnce(_ repetitions: [ResultBundle.Repeated], resolving: (TestID) -> TestID = { $0 }) -> MobileText? {
        guard let start = testResultsStart else { return nil }
        let counted = Dictionary(repetitions.map { ($0.test, $0) }, uniquingKeysWith: { first, _ in first })
        var end = start + 1
        while end < lines.count, !lines[end].isBlank, !lines[end].isSummary { end += 1 }
        var seen: Set<String> = [], kept: [Line] = [], keepsReason = true, changed = false
        for line in lines[(start + 1)..<end] {
            if case .skipReason = line.kind {
                if keepsReason { kept.append(line) }
                continue
            }
            guard let listed = line.text.firstMatch(of: #/^(\s*)\S+\s+(\S+?\/\S+) \([\d.]+s\)$/#) else {
                kept.append(line)
                keepsReason = true
                continue
            }
            let name = String(listed.2)
            keepsReason = seen.insert(name).inserted
            guard keepsReason else {
                changed = true
                continue
            }
            if let runs = counted[resolving(TestID(xcresultID: name)).shown], runs.verdict != .none {
                let said = runs.failed > 0 ? "❌ \(name): failed \(runs.failed) of \(runs.runs) runs" : "✅ \(name): \(MobileBuildMCPLine.passedRuns(runs.passed, of: runs.runs))"
                kept.append(Line(String(listed.1) + said))
                changed = true
            } else {
                kept.append(line)
            }
        }
        guard changed else { return nil }
        return MobileText(lines: Array(lines[...start]) + kept + Array(lines[end...]))
    }

    /// MobileBuildMCP lists lines of the compiler's excerpts as errors of their own, its caret line (`✗ |   \`- error: …`)
    /// and a source line whose code holds `error: ` (`✗ 3 | func log(error: String)`), and the coverage runtime's error
    /// that isn't the run's. This drops them and corrects the count.
    func withoutExcerpts() -> MobileText? {
        var kept: [Line] = []
        var dropped = 0
        for line in lines {
            if line.entry?.isExcerpt == true || line.isCoverageRuntime {
                dropped += 1
                if kept.last?.isBlank == true { kept.removeLast() }
                continue
            }
            kept.append(line)
        }
        guard dropped > 0 else { return nil }
        if let index = kept.firstIndex(where: { $0.isHeading(.errors) }), let header = MobileBuildMCPLine.errorCount(in: kept[index].text) {
            if header.count > dropped {
                kept[index] = Line(kept[index].text.replacingCharacters(in: header.range, with: "Errors (\(header.count - dropped)):"))
            } else {
                // Nothing it listed was an error of the run's: the section goes, with the blank line after it.
                kept.remove(at: index)
                if index < kept.count, kept[index].isBlank { kept.remove(at: index) }
            }
        }
        return MobileText(lines: kept)
    }

    /// The text with only the warnings `keep` holds, each with its location line, and one line in their section saying
    /// how many it left out, under a heading that then counts the warnings it lists, or with no heading after the run's
    /// header; nil when it leaves none out. `leftOut` words the warnings it dropped and those a cut inside the list took
    /// before they could be read, the run's `warningCount` less the warnings listed.
    func keepingWarnings(_ keep: (RepeatedWarnings.Warning) -> Bool, leftOut: (_ dropped: Int, _ cut: Int) -> String) -> MobileText? {
        let all = warnings
        var kept: [Line] = []
        var dropped = 0
        var next = 0
        var skipping = Set<Int>()
        for (index, line) in lines.enumerated() {
            if skipping.contains(index) { continue }
            guard line.warning != nil else {
                kept.append(line)
                continue
            }
            let warning = all[next]
            next += 1
            if keep(warning) {
                kept.append(line)
                continue
            }
            dropped += 1
            // Its location line goes with it, and the blank line after, so the section keeps one between warnings.
            if location(after: index) != nil { skipping.insert(index + 1) }
            let after = location(after: index) != nil ? index + 2 : index + 1
            if after < lines.count, lines[after].isBlank { skipping.insert(after) }
        }
        let cut = warningCount - all.count
        guard dropped > 0 || cut > 0 else { return nil }
        let listed = all.count - dropped
        let heading = kept.firstIndex { MobileBuildMCPLine.warningsCount(in: $0.text) != nil }
        if let heading { kept[heading] = Line("Warnings (\(listed)):") }
        let anchor = heading ?? kept.firstIndex { !$0.isBlank && $0.warning == nil } ?? 0
        let at = anchor + 1 < kept.count && kept[anchor + 1].isBlank ? anchor + 2 : anchor + 1
        kept.insert(contentsOf: [Line("  " + leftOut(dropped, cut)), Line("")], at: min(at, kept.count))
        return MobileText(lines: kept)
    }

    /// A warning that fires in several places is listed once for each, its message and then its
    /// location; this lists it once, with how many times and every place, where it was first listed.
    func collapsingWarnings() -> MobileText? {
        guard let groups = RepeatedWarnings.grouped(warnings) else { return nil }
        let repeated = Dictionary(uniqueKeysWithValues: groups.filter { $0.count > 1 }.map { ($0.message, $0) })
        var listed: Set<String> = []
        var kept: [Line] = []
        var placeOfDropped: Int?
        for (index, line) in lines.enumerated() where index != placeOfDropped {
            guard let warning = line.warning, let group = repeated[warning.message] else {
                kept.append(line)
                continue
            }
            placeOfDropped = location(after: index) != nil ? index + 1 : nil
            if listed.insert(warning.message).inserted {
                kept.append(Line(warning.indent + "⚠ " + RepeatedWarnings.line(group)))
            } else if kept.last?.isBlank == true {
                kept.removeLast()
            }
        }
        return MobileText(lines: kept)
    }
}
