import Foundation

/// A pull request's evidence from what xcrew knows of its branch: a Markdown block safe to paste into the PR, and apart
/// from it, the local images for the person to attach. The block never holds a path of this Mac or an id of its devices.
public enum EvidencePack {
    /// What a red test the newest run in its scope didn't run is said to be; the mod's ledger says it in the same words.
    public static let notInNewestRun = "not in the newest run of its scope"

    /// The block to paste, and the images to attach, which never go inside it.
    public struct Text: Sendable, Equatable {
        public let block: String
        /// A line for the person about the block, printed apart from it.
        public let said: String?
        public let attach: String?
    }

    /// The longest pull request body GitHub's API takes, as reported, in a unit it doesn't name (docs/findings.md,
    /// *A pull request body's limit*).
    static let gitHubBodyLimit = 65_536

    /// For a block GitHub may refuse as a pull request's body, a line saying so: counted in UTF-8 bytes, which no text
    /// has fewer of than characters, code points or UTF-16 units, so the line is never missing where GitHub would refuse.
    static func lengthSaid(of block: String) -> String? {
        guard block.utf8.count > gitHubBodyLimit else { return nil }
        return "For you, not the PR: this block is \(block.count) characters, \(block.utf8.count) bytes in UTF-8, and GitHub may refuse it as a pull request's body: its API refuses one past \(gitHubBodyLimit) characters (its error text; it doesn't say in what unit)."
    }

    /// The block's heading, which the routing rules name.
    public static let heading = "## Evidence"

    /// The pack for the ledger the mod holds, with each red-to-green test's images read again from its failing
    /// run's result bundle, which `open` opens. Nil when there's nothing to say.
    public static func make(_ input: EvidenceInput, project: Project, machine: Machine, open: @escaping @Sendable (String) -> ResultBundle) async -> Text? {
        async let changed = changedLines(project: project, machine: machine)
        let images = machine.cacheFolder.appending(path: "images")
        var parts: [[String]] = []
        var attach: [String] = []

        let greened = input.ledger.compactMap { entry in entry.green.map { (entry, $0) } }
        if !greened.isEmpty {
            let looked = await imagesOf(greened.map(\.0), open: open, keptIn: images)
            var rows: [Row] = []
            var attached: Set<[String]> = []
            let (canonical, root) = (project.canonicalRoot + "/", project.root.path + "/")
            let spelled = { (scope: String) in canonical == root ? scope : scope.replacingOccurrences(of: canonical, with: root) }
            for ((entry, green), found) in zip(greened, looked) {
                let flaky = entry.flaky.flatMap { flaky in flaky.needed.map { " Flaky: it failed \(flaky.failed) of \(flaky.runs) runs, then passed \(flaky.passes ?? 0) in a row in repeated runs, of \($0) needed." } } ?? ""
                rows.append(Row(entry: entry, red: spelled(entry.red.scope), green: spelled(green.scope), said: "\(found.said)\(flaky)"))
                if let paths = found.paths, attached.insert(paths).inserted { attach += ["- `\(TestID(xcresultID: entry.test).shown)`, \(found.label.lowercased()):"] + paths.map { "  \($0)" } }
            }
            var lines = ["Tests this branch took from red to green:"]
            // As the ledger does, a scope the tests share is named once above them, but in the words of a pull request's
            // reader, "failed" and "passed", where the ledger's own reader reads "red" and "green".
            for group in grouped(rows, by: { [$0.red, $0.green] }) {
                let first = group[0], red = first.red, green = first.green
                if group.count == 1 {
                    lines.append("- `\(first.entry.test)`: failed in `\(red)`\(quotedMessage(first.entry.red.message)), then passed in `\(green)`.\(first.said)")
                } else {
                    lines.append("- \(group.count) tests failed" + (red == green ? ", then passed, in `\(green)`:" : " in `\(red)`, then passed in `\(green)`:"))
                    lines += group.map { "  - `\($0.entry.test)`\(quotedMessage($0.entry.red.message)).\($0.said)" }
                }
            }
            parts.append(lines)
        }

        let red = input.ledger.filter { $0.green == nil }
        if !red.isEmpty {
            let lines = red.map { entry in
                "- `\(entry.test)`: " + quoted(entry.red.message ?? "failed") + (entry.flaky.map { flaky in
                    ", flaky, failing \(flaky.failed) of \(flaky.runs) runs" + (flaky.needed.map { ", passed \(flaky.passes ?? 0) of the \($0) needed \(FlakyMark.passesCountedFrom)" } ?? "")
                } ?? "") + (entry.unseen == nil ? "" : ", \(Self.notInNewestRun)")
            }
            parts.append(["Still red:"] + lines)
        }
        if input.ledger.contains(where: { $0.flaky?.needed != nil }) { parts.append([FlakyMark.neededMeaning]) }

        let changedLines = await changed
        if !changedLines.isEmpty { parts.append(["Changed lines:"] + changedLines) }

        guard !parts.isEmpty else { return nil }
        let block = scrubbed(([heading] + parts.map { $0.joined(separator: "\n") }).joined(separator: "\n\n"), roots: [project.root.path, project.canonicalRoot])
        return Text(block: block, said: lengthSaid(of: block), attach: attach.isEmpty ? nil : (["Images to attach (for you, not the PR):"] + attach).joined(separator: "\n"))
    }

    /// What a red-to-green test's line says of its failing run's images, and their paths when there are any.
    struct Found: Sendable {
        var label = ""
        var said = ""
        var paths: [String]?

        /// Images kept for the test, which its line names by `label` and the person attaches.
        static func attached(_ label: String, paths: [String]) -> Found {
            Found(label: label, said: " \(label): attached below.", paths: paths)
        }
    }

    /// Each entry's images, in their order: those of one run's bundle and one suite from one export of that suite, a few
    /// exports at a time, which share that limit with the reads each starts. The share is fixed when the reads begin, so a
    /// suite's reads keep it after the other exports end.
    static func imagesOf(_ entries: [EvidenceInput.Entry], open: @escaping @Sendable (String) -> ResultBundle, keptIn images: URL) async -> [Found] {
        var results = [Found](repeating: Found(), count: entries.count)
        var readable: [(index: Int, bundle: String)] = []
        for (index, entry) in entries.enumerated() {
            guard let path = entry.red.bundle else {
                results[index] = Found(said: " Its images aren't known: its failing run was recorded before xcrew kept the run's result bundle.")
                continue
            }
            guard FileManager.default.fileExists(atPath: path) else {
                results[index] = Found(said: " Its failing run's result bundle is gone, and its images with it.")
                continue
            }
            readable.append((index, path))
        }
        let reads = grouped(readable) { read in
            let test = TestID(xcresultID: entries[read.index].test)
            return [read.bundle, test.suite.isEmpty ? test.xcresultID : test.suite]
        }
        let within = max(1, FailureNotes.mostAtOnce / min(max(reads.count, 1), FailureNotes.mostAtOnce))
        let found = await inOrder(reads) { read in
            await kept(of: read.map { TestID(xcresultID: entries[$0.index].test) }, in: open(read[0].bundle), keptIn: images, atOnce: within)
        }
        for (read, kept) in zip(reads, found) {
            for (entry, one) in zip(read, kept) { results[entry.index] = one }
        }
        for path in Set(readable.map(\.bundle)) {
            let run = open(path).runFolder(in: images)
            if FileManager.default.fileExists(atPath: run.path) { FailureImages.record(run) }
        }
        return results
    }

    /// The images of `tests`, all of one suite or one test spelled however the ledger spelled it, in their order, from
    /// one export: the suite's, or the test's alone. A test repeated is read once. With no manifest to name each test's
    /// files, as when the export failed (docs/findings.md, *One export a suite*), each test of a suite is read from an
    /// export of its own; a lone test, read so already, still gets its screen at the failure from any files it wrote,
    /// which name it without a manifest.
    static func kept(of tests: [TestID], in bundle: ResultBundle, keptIn images: URL, atOnce: Int = FailureNotes.mostAtOnce) async -> [Found] {
        var seen: Set<TestID> = []
        let unique = tests.filter { seen.insert($0).inserted }
        let run = bundle.runFolder(in: images)
        let lone = unique.count == 1
        let read: [Found]? = await bundle.attachments(identifiedBy: lone ? unique[0].xcresultID : unique[0].suite, onlyFailures: false) { export -> [Found]? in
            let named = FileManager.default.fileExists(atPath: export.appending(path: "manifest.json").path)
            guard named || lone else { return nil }
            let files = Look.files(in: export)
            guard named || !files.isEmpty else { return [Found()] }
            let snapshots = unique.map { named ? FailureImages.keep(of: $0, from: export, in: run) : nil }
            let unseen = zip(unique, snapshots).filter { $0.1 == nil }.map(\.0)
            let screens = await inOrder(unseen, atOnce: atOnce) { test -> FailureScreen? in
                guard let failed = FailedRun.runs(activities: await bundle.activities(of: test))?.first(where: \.hasRecording) else { return nil }
                return await FailureScreen.keep(of: test, run: failed, files: files, in: run)
            }
            let screenOf = Dictionary(zip(unseen, screens).compactMap { test, screen in screen.map { (test, $0) } }) { first, _ in first }
            return zip(unique, snapshots).map { test, snapshot in
                if let snapshot { return Found.attached("Images from its failing run", paths: snapshot.shown) }
                return screenOf[test].map { Found.attached("The screen when it failed", paths: [$0.path]) } ?? Found()
            }
        }
        let found: [Found]
        if let read { found = read } else { found = await inOrder(unique, atOnce: atOnce) { await kept(of: [$0], in: bundle, keptIn: images, atOnce: 1)[0] } }
        let foundOf = Dictionary(zip(unique, found)) { first, _ in first }
        return tests.map { foundOf[$0] ?? Found() }
    }

    /// `work` on each item, `atOnce` at a time, its answers in the items' order.
    static func inOrder<Item: Sendable, Answer: Sendable>(_ items: [Item], atOnce: Int = FailureNotes.mostAtOnce, _ work: @escaping @Sendable (Item) async -> Answer) async -> [Answer] {
        await withTaskGroup(of: (Int, Answer).self) { group in
            var pending = items.enumerated().makeIterator()
            func next() {
                guard let (index, item) = pending.next() else { return }
                group.addTask { (index, await work(item)) }
            }
            for _ in 0..<max(1, atOnce) { next() }
            var answers = [Answer?](repeating: nil, count: items.count)
            while let (index, answer) = await group.next() {
                answers[index] = answer
                next()
            }
            return answers.map { $0! }
        }
    }

    /// One run's say on the changed lines: what it was, the file that dates it, and its sentence.
    typealias Said = (what: String, dated: URL, sentence: String)

    /// What the branch's test runs' coverage and the newest build's warnings say of the lines this branch changed,
    /// in this project's MobileBuildMCP workspace, each dated by its run and said to be older than the last commit when it is.
    static func changedLines(project: Project, machine: Machine) async -> [String] {
        let runner = machine.runner
        guard case let .success(change) = await GitChanges.since(nil, in: project, using: runner) else { return [] }
        async let committed = runner.run(["git", "-C", project.root.path, "log", "-1", "--format=%ct"], stdin: nil)
        async let coverage = BranchCoverage.read(change: change, project: project, machine: machine)
        async let warnings: Said? = {
            guard let log = RunLog.newestBuild(project: project.root, home: machine.home), let text = try? String(contentsOf: log, encoding: .utf8) else { return nil }
            let found = BuildLog.warnings(in: text)
            guard let inChanged = await ChangedLines.warnings(found, in: change, project: project, using: runner),
                  let sentence = Report.warningsSentence(inChanged, of: found.count, rest: nil)
            else { return nil }
            return ("the build", log, sentence)
        }()
        let lastCommit = TimeInterval(await committed.stdout.trimmingCharacters(in: .whitespacesAndNewlines)).map(Date.init(timeIntervalSince1970:))
        let tested = await coverage?.line(lastCommit: lastCommit)
        let built = await warnings.map { "- \(when($0.what, at: modified($0.dated), lastCommit: lastCommit)): \($0.sentence)" }
        return [tested, built].compactMap { $0 }
    }

    /// When the file was last modified; nil when that can't be read, as for a file that isn't there.
    static func modifiedIfKnown(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    static func modified(_ url: URL) -> Date {
        modifiedIfKnown(url) ?? .distantPast
    }

    /// A red-to-green test, the scopes it failed and passed in, each spelled through the project's one root, and what its
    /// line says after its message.
    struct Row {
        let entry: EvidenceInput.Entry
        let red: String
        let green: String
        let said: String
    }

    /// A failing run's message as its line gives it, ` ("message")`, or nothing without one.
    static func quotedMessage(_ message: String?) -> String {
        message.map { " (\(quoted($0)))" } ?? ""
    }

    /// `items` in groups by `key`, each where its first item stood.
    private static func grouped<Item, Key: Hashable>(_ items: [Item], by key: (Item) -> Key) -> [[Item]] {
        var order: [Key] = []
        var groups: [Key: [Item]] = [:]
        for item in items {
            let shared = key(item)
            if groups[shared] == nil { order.append(shared) }
            groups[shared, default: []].append(item)
        }
        return order.compactMap { groups[$0] }
    }

    static func quoted(_ message: String) -> String {
        "\"\(message)\""
    }

    /// The text with every path in the project made relative to its root, every other absolute or home path cut to its
    /// file's name, and every UUID, a simulator's or a device's, replaced.
    static func scrubbed(_ text: String, roots: [String]) -> String {
        var text = text
        for root in Set(roots).sorted(by: { $0.count > $1.count }) where !root.isEmpty { text = text.replacingOccurrences(of: root + "/", with: "") }
        // A path starts the text, a `file://` URL, or follows what can't be part of a word, a web URL or a relative path.
        text = text.replacing(/(^|file:\/\/|[^\w:\/.])~?\/(?:[^\s\/"'()\[\],;`]+\/)+([^\s\/"'()\[\],;`]+)/) { ($0.output.1 == "file://" ? "" : $0.output.1) + $0.output.2 }
        // A simulator's UUID, and a physical device's id: 8 hex digits, then 16.
        return text.replacing(/[0-9A-Fa-f]{8}-(?:[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}|[0-9A-Fa-f]{16})/, with: "<id>")
    }

    /// `From the test run of 2026-10-30 14:24 UTC`, said to be older than the branch's last commit when it is.
    static func when(_ what: String, at: Date, lastCommit: Date?) -> String {
        when(what, of: stamp(at), at: at, lastCommit: lastCommit)
    }

    /// `From <what> of <stamps>`, said to be older than the branch's last commit when `at`, its newest, is.
    static func when(_ what: String, of stamps: String, at: Date, lastCommit: Date?) -> String {
        let said = "From \(what) of \(stamps)"
        guard let lastCommit, at < lastCommit else { return said }
        return "\(said), older than the branch's last commit (\(stamp(lastCommit)))"
    }

    static func stamp(_ date: Date) -> String {
        let style = Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits) UTC",
            timeZone: .gmt, calendar: Calendar(identifier: .gregorian))
        return date.formatted(style)
    }
}
