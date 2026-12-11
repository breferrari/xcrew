import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// A pull request's evidence: the block to paste, and apart from it the images to attach.
@Suite struct EvidenceTests {
    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13])
    /// 2026-10-30 14:24 UTC, in the mod's milliseconds.
    static let at = 1_793_370_240_000.0

    static func entry(_ test: String, message: String = "failed", redIn redScope: String = "test_sim · App", greenIn greenScope: String = "test_sim · App", green: Bool = true, bundle: String? = nil, flaky: (Int, Int)? = nil) -> String {
        let red = #"{"scope":"\#(redScope)","at":\#(at),"message":"\#(message)"\#(bundle.map { #","bundle":"\#($0)""# } ?? "")}"#
        let passed = green ? #","green":{"scope":"\#(greenScope)","at":\#(at + 60_000)}"# : ""
        let marked = flaky.map { #","flaky":{"failed":\#($0.0),"runs":\#($0.1)}"# } ?? ""
        return #"{"test":"\#(test)","red":\#(red),"failing":"\#(redScope)"\#(passed)\#(marked),"last":\#(at)}"#
    }

    /// The input as the mod sends it; with `times`, as a mod before run times left the evidence sent it.
    static func input(_ entries: [String], times: [String]? = nil) throws -> EvidenceInput {
        let listed = times.map { #","times":["# + $0.map { #""\#($0)""# }.joined(separator: ",") + "]" } ?? ""
        return try JSONDecoder().decode(EvidenceInput.self, from: Data(#"{"ledger":[\#(entries.joined(separator: ","))]\#(listed)}"#.utf8))
    }

    static func pack(_ input: EvidenceInput, project: Project = .temporary(), open: @escaping @Sendable (String) -> ResultBundle = { ResultBundle(path: $0, runner: FakeRunner()) }) async -> EvidencePack.Text? {
        await EvidencePack.make(input, project: project, machine: CheckContext.fake(project: project).machine, open: open)
    }

    @Test func testsTakenFromRedToGreenAndThoseStillRedAreListed() async throws {
        let text = try #require(await Self.pack(try Self.input([
            Self.entry("CardTests/testCard", message: "Snapshot does not match reference."),
            Self.entry("Suite/testOther", message: "XCTAssertEqual failed", green: false),
            Self.entry("Suite/testFlaky", green: false, flaky: (2, 5)),
        ])))
        #expect(text.block == """
            ## Evidence

            Tests this branch took from red to green:
            - `CardTests/testCard`: failed in `test_sim · App` ("Snapshot does not match reference."), then passed in `test_sim · App`. Its images aren't known: its failing run was recorded before xcrew kept the run's result bundle.

            Still red:
            - `Suite/testOther`: "XCTAssertEqual failed"
            - `Suite/testFlaky`: "failed", flaky, failing 2 of 5 runs
            """)
        #expect(text.attach == nil)
    }

    /// Run times a mod from before they left the evidence still sends are read past: a reviewer acts on test results,
    /// coverage and warnings.
    @Test func anOlderModsRunTimesAreLeftOut() async throws {
        let text = try #require(await Self.pack(try Self.input([Self.entry("Suite/testOther", green: false)], times: ["test_sim · App: usually 1m 20s, 312 tests"])))
        #expect(text.block == """
            ## Evidence

            Still red:
            - `Suite/testOther`: "failed"
            """)
    }

    /// With every run started before the changes, the block says so rather than nothing.
    @Test func noRunThatSpeaksIsSaid() {
        #expect(BranchCoverage(sentence: "", finished: []).line(lastCommit: nil) == "- No test run here speaks for the changed lines: each started before their last change.")
    }

    /// A file whose date can't be read has no date, so no run counts as compiling it as it is.
    @Test func aFileWhoseDateCantBeReadHasNone() {
        #expect(EvidencePack.modifiedIfKnown(URL(fileURLWithPath: "/nonexistent/xcrew/Cart.swift")) == nil)
    }

    /// A red test the newest run in its scope didn't run, as one deleted since it failed, says so.
    @Test func aRedTestTheNewestRunDidntRunSaysSo() async throws {
        let gone = Self.entry("Suite/testGone", green: false).replacingOccurrences(of: #","last""#, with: #","unseen":{"scope":"test_sim · App","at":\#(Self.at + 120_000)},"last""#)
        let text = try #require(await Self.pack(try Self.input([gone])))
        #expect(text.block == """
            ## Evidence

            Still red:
            - `Suite/testGone`: "failed", not in the newest run of its scope
            """)
    }

    /// A flaky test says how many of the passes in a row it needs it has, still red, and how many it passed once green,
    /// with what the number needed means said once.
    @Test func aFlakyTestSaysThePassesItNeeds() async throws {
        let counted = { (passes: Int, settled: Bool) in #","flaky":{"failed":1,"runs":5,"passes":\#(passes),"needed":14,"settled":\#(settled)}"# }
        let red = Self.entry("Suite/testFlaky", green: false).replacingOccurrences(of: #","last""#, with: counted(10, false) + #","last""#)
        let green = Self.entry("Suite/testFixed").replacingOccurrences(of: #","last""#, with: counted(14, true) + #","last""#)
        let text = try #require(await Self.pack(try Self.input([green, red])))
        #expect(text.block == """
            ## Evidence

            Tests this branch took from red to green:
            - `Suite/testFixed`: failed in `test_sim · App` ("failed"), then passed in `test_sim · App`. Its images aren't known: its failing run was recorded before xcrew kept the run's result bundle. Flaky: it failed 1 of 5 runs, then passed 14 in a row in repeated runs, of 14 needed.

            Still red:
            - `Suite/testFlaky`: "failed", flaky, failing 1 of 5 runs, passed 10 of the 14 needed in repeated runs since

            Passes needed: enough in a row that a test failing at the rate it was seen failing would pass them all under 5% of the time. From few runs, that rate can understate a rarer flake.
            """)
    }

    /// The images of a red-to-green test's failing run, read again from its result bundle: named in the block by a label
    /// the person replaces, listed with their paths only outside it. The run's size is recorded once they're kept: three
    /// images of the PNG header's 12 bytes, 36.
    @Test func aRedToGreenTestsImagesAreListedOutsideTheBlock() async throws {
        let root = Self.scratch()
        let red = root.appending(path: "test_sim_1.xcresult"), export = root.appending(path: "export")
        for folder in [red, export] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        for name in ["R", "F", "D"] { try Self.png.write(to: export.appending(path: name)) }
        try Data(#"[{"testIdentifier":"CardTests/testCard()","attachments":[{"exportedFileName":"D","suggestedHumanReadableName":"difference_2_U.png"},{"exportedFileName":"R","suggestedHumanReadableName":"reference_0_U.png"},{"exportedFileName":"F","suggestedHumanReadableName":"failure_1_U.png"}]}]"#.utf8)
            .write(to: export.appending(path: "manifest.json"))
        let project = Project.temporary()
        let text = try #require(await Self.pack(try Self.input([Self.entry("CardTests/testCard", bundle: red.path)]), project: project) {
            ResultBundle(path: $0, runner: FakeRunner(), exportFolder: { export })
        })
        #expect(text.block.contains("then passed in `test_sim · App`. Images from its failing run: attached below."), "\(text.block)")
        let kept = project.root.appending(path: "home/Library/Caches/xcrew/images/test_sim_1/CardTests/testCard")
        #expect(try String(contentsOf: project.root.appending(path: "home/Library/Caches/xcrew/images/test_sim_1/\(FailureImages.sizeRecord)"), encoding: .utf8) == "36")
        #expect(text.attach == """
            Images to attach (for you, not the PR):
            - `CardTests/testCard`, images from its failing run:
              \(kept.appending(path: "reference_0_U.png").path)
              \(kept.appending(path: "failure_1_U.png").path)
              \(kept.appending(path: "difference_2_U.png").path)
            """)
        #expect(!text.block.contains(kept.path))
    }

    @Test func aFailingRunWhoseBundleIsGoneSaysSo() async throws {
        let text = try #require(await Self.pack(try Self.input([Self.entry("CardTests/testCard", bundle: "/nonexistent/test_sim_1.xcresult")])))
        #expect(text.block.contains("then passed in `test_sim · App`. Its failing run's result bundle is gone, and its images with it."), "\(text.block)")
    }

    /// The block is pasted into a pull request: no path of this Mac, no id of its devices, no DerivedData.
    @Test func theBlockHoldsNoLocalPathOrDeviceID() async throws {
        let project = Project.temporary()
        let message = "XCTAssertEqual failed at \(project.root.path)/Tests/CardTests.swift:12 on 0A1B2C3D-0000-4000-8000-1234567890AB, see /Users/someone/Library/Developer/Xcode/DerivedData/App-abc/Logs/x.log"
        let text = try #require(await Self.pack(try Self.input([Self.entry("CardTests/testCard", message: message, green: false)]), project: project))
        #expect(text.block.contains("\"XCTAssertEqual failed at Tests/CardTests.swift:12 on <id>, see x.log\""), "\(text.block)")
        for leak in ["/Users/", "/private/", "DerivedData", project.root.path, "0A1B2C3D"] { #expect(!text.block.contains(leak), "\(leak)") }
    }

    /// Any absolute or home path, not only those under a known folder, is cut to its file's name.
    @Test func everyPathOutsideTheProjectIsCutToItsFileName() async throws {
        let message = "see ~/Library/Developer/MobileBuildMCP/workspaces/App-1/logs/build_sim_1.log and /usr/local/lib/tool/rules.yml, not Sources/App/Card.swift"
        let text = try #require(await Self.pack(try Self.input([Self.entry("CardTests/testCard", message: message, green: false)])))
        #expect(text.block.contains("\"see build_sim_1.log and rules.yml, not Sources/App/Card.swift\""), "\(text.block)")
    }

    /// A path in a `file://` URL is a path of this Mac too, and a physical device's id is 8 and 16 hex digits.
    @Test func aFileURLsPathAndADevicesIDAreScrubbed() async throws {
        let message = "see file:///Users/someone/Library/Developer/Xcode/DerivedData/App-abc/Logs/shot.png on 00008110-001A2B3C4D5E801E"
        let text = try #require(await Self.pack(try Self.input([Self.entry("CardTests/testCard", message: message, green: false)])))
        #expect(text.block.contains("\"see shot.png on <id>\""), "\(text.block)")
    }

    @Test func aBranchWithNothingToSayGivesNoBlock() async throws {
        #expect(await Self.pack(try Self.input([])) == nil)
    }

    @Test func coverageOrWarningsFromARunOlderThanTheLastCommitSaySo() {
        let run = Date(timeIntervalSince1970: Self.at / 1000), commit = run.addingTimeInterval(36 * 60)
        #expect(EvidencePack.when("the test run", at: run, lastCommit: commit) == "From the test run of 2026-10-30 14:24 UTC, older than the branch's last commit (2026-10-30 15:00 UTC)")
        #expect(EvidencePack.when("the test run", at: commit, lastCommit: run) == "From the test run of 2026-10-30 15:00 UTC")
        #expect(EvidencePack.when("the build", at: run, lastCommit: nil) == "From the build of 2026-10-30 14:24 UTC")
    }

    /// A run of six suites, as a branch's tests are run together, from neutral names.
    static let sixSuites = "test_sim · App › AppTests/CartTests, AppTests/CheckoutTests, AppTests/ProfileTests, AppTests/SearchTests, AppTests/SettingsTests, AppTests/StoreTests"

    static let unknown = "Its images aren't known: its failing run was recorded before xcrew kept the run's result bundle."

    /// The field's shape: twelve tests turned red and green by one run of six suites. The scope is named once, and every
    /// test is listed with its message.
    @Test func twelveTestsSharingAScopeNameItOnce() async throws {
        let tests = (1...12).map { "CartTests/testCase\($0)" }
        let text = try #require(await Self.pack(try Self.input(tests.map { Self.entry($0, message: "failed \($0)", redIn: Self.sixSuites, greenIn: Self.sixSuites) })))
        #expect(text.block == """
            ## Evidence

            Tests this branch took from red to green:
            - 12 tests failed, then passed, in `\(Self.sixSuites)`:
              - `CartTests/testCase1` ("failed CartTests/testCase1"). \(Self.unknown)
              - `CartTests/testCase2` ("failed CartTests/testCase2"). \(Self.unknown)
              - `CartTests/testCase3` ("failed CartTests/testCase3"). \(Self.unknown)
              - `CartTests/testCase4` ("failed CartTests/testCase4"). \(Self.unknown)
              - `CartTests/testCase5` ("failed CartTests/testCase5"). \(Self.unknown)
              - `CartTests/testCase6` ("failed CartTests/testCase6"). \(Self.unknown)
              - `CartTests/testCase7` ("failed CartTests/testCase7"). \(Self.unknown)
              - `CartTests/testCase8` ("failed CartTests/testCase8"). \(Self.unknown)
              - `CartTests/testCase9` ("failed CartTests/testCase9"). \(Self.unknown)
              - `CartTests/testCase10` ("failed CartTests/testCase10"). \(Self.unknown)
              - `CartTests/testCase11` ("failed CartTests/testCase11"). \(Self.unknown)
              - `CartTests/testCase12` ("failed CartTests/testCase12"). \(Self.unknown)
            """)
    }

    /// Tests red in a selection and green in the whole suite name each scope once.
    @Test func testsRedInOneScopeAndGreenInAnotherNameEachOnce() async throws {
        let selection = "test_sim · App › AppTests/CartTests"
        let entries = (1...3).map { Self.entry("CartTests/test\($0)", redIn: selection, greenIn: "test_sim · App") }
        let text = try #require(await Self.pack(try Self.input(entries)))
        #expect(text.block == """
            ## Evidence

            Tests this branch took from red to green:
            - 3 tests failed in `\(selection)`, then passed in `test_sim · App`:
              - `CartTests/test1` ("failed"). \(Self.unknown)
              - `CartTests/test2` ("failed"). \(Self.unknown)
              - `CartTests/test3` ("failed"). \(Self.unknown)
            """)
    }

    /// A test alone in its pair of scopes keeps its one line, naming both, even beside a test red in the same scope and
    /// green in another.
    @Test func aTestAloneInItsScopesKeepsItsLine() async throws {
        let selection = "test_sim · App › AppTests/CartTests"
        let text = try #require(await Self.pack(try Self.input([Self.entry("CartTests/test1", redIn: selection, greenIn: selection), Self.entry("CartTests/test2", redIn: selection)])))
        #expect(text.block == """
            ## Evidence

            Tests this branch took from red to green:
            - `CartTests/test1`: failed in `\(selection)` ("failed"), then passed in `\(selection)`. \(Self.unknown)
            - `CartTests/test2`: failed in `\(selection)` ("failed"), then passed in `test_sim · App`. \(Self.unknown)
            """)
    }

    /// Groups keep the order of their first tests, a test alone in its scopes keeps its line, a flaky test's clause
    /// stays with it, and a message with a backtick is quoted as it is.
    @Test func interleavedGroupsKeepTheirFirstTestsOrder() async throws {
        let selection = "test_sim · App › AppTests/CartTests"
        let text = try #require(await Self.pack(try Self.input([
            Self.entry("CartTests/testA", redIn: selection),
            Self.entry("StoreTests/testB", message: "expected `nil`"),
            Self.entry("CartTests/testC", redIn: selection).replacingOccurrences(of: #","last""#, with: #","flaky":{"failed":2,"runs":5,"passes":14,"needed":14,"settled":true},"last""#),
            Self.entry("StoreTests/testD"),
            Self.entry("ProfileTests/testE", redIn: "test_sim · App › AppTests/ProfileTests", greenIn: "test_sim · App › AppTests/ProfileTests"),
        ])))
        #expect(text.block == """
            ## Evidence

            Tests this branch took from red to green:
            - 2 tests failed in `\(selection)`, then passed in `test_sim · App`:
              - `CartTests/testA` ("failed"). \(Self.unknown)
              - `CartTests/testC` ("failed"). \(Self.unknown) Flaky: it failed 2 of 5 runs, then passed 14 in a row in repeated runs, of 14 needed.
            - 2 tests failed, then passed, in `test_sim · App`:
              - `StoreTests/testB` ("expected `nil`"). \(Self.unknown)
              - `StoreTests/testD` ("failed"). \(Self.unknown)
            - `ProfileTests/testE`: failed in `test_sim · App › AppTests/ProfileTests` ("failed"), then passed in `test_sim · App › AppTests/ProfileTests`. \(Self.unknown)

            Passes needed: enough in a row that a test failing at the rate it was seen failing would pass them all under 5% of the time. From few runs, that rate can understate a rarer flake.
            """)
    }

    /// Every test still red is listed: the block is read in a pull request, where no ledger can be opened.
    @Test func everyStillRedTestIsListed() async throws {
        let tests = (1...12).map { "CartTests/testRed\($0)" }
        let text = try #require(await Self.pack(try Self.input(tests.map { Self.entry($0, green: false) })))
        #expect(text.block == """
            ## Evidence

            Still red:
            - `CartTests/testRed1`: "failed"
            - `CartTests/testRed2`: "failed"
            - `CartTests/testRed3`: "failed"
            - `CartTests/testRed4`: "failed"
            - `CartTests/testRed5`: "failed"
            - `CartTests/testRed6`: "failed"
            - `CartTests/testRed7`: "failed"
            - `CartTests/testRed8`: "failed"
            - `CartTests/testRed9`: "failed"
            - `CartTests/testRed10`: "failed"
            - `CartTests/testRed11`: "failed"
            - `CartTests/testRed12`: "failed"
            """)
    }

    /// One scope spelled through the project's two roots, as a symlinked temporary folder gives, is one scope to the
    /// reader, and one group.
    @Test func aScopeSpelledThroughEitherRootIsOneGroup() async throws {
        let real = Project.temporary()
        let link = FileManager.default.temporaryDirectory.appending(path: "xcrew-tests-link-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real.root)
        defer { try? FileManager.default.removeItem(at: link) }
        let project = Project(root: link)
        try #require(project.root.path != project.canonicalRoot)
        let (plain, canonical) = ("test_plan · \(project.root.path)/App.xctestplan", "test_plan · \(project.canonicalRoot)/App.xctestplan")
        let text = try #require(await Self.pack(try Self.input([
            Self.entry("A/test1", redIn: plain, greenIn: plain), Self.entry("A/test2", redIn: canonical, greenIn: canonical), Self.entry("A/test3", redIn: plain, greenIn: canonical),
        ]), project: project))
        #expect(text.block == """
            ## Evidence

            Tests this branch took from red to green:
            - 3 tests failed, then passed, in `test_plan · App.xctestplan`:
              - `A/test1` ("failed"). \(Self.unknown)
              - `A/test2` ("failed"). \(Self.unknown)
              - `A/test3` ("failed"). \(Self.unknown)
            """)
    }

    /// Two plans of one name in different folders outside the project are two scopes, though the block names each by
    /// its file.
    @Test func scopesThatOnlyScrubAlikeStayApart() async throws {
        let (a, b) = ("test_plan · /opt/a/Shared.xctestplan", "test_plan · /opt/b/Shared.xctestplan")
        let text = try #require(await Self.pack(try Self.input([Self.entry("A/test1", redIn: a, greenIn: b), Self.entry("A/test2", redIn: a, greenIn: a)])))
        #expect(text.block == """
            ## Evidence

            Tests this branch took from red to green:
            - `A/test1`: failed in `test_plan · Shared.xctestplan` ("failed"), then passed in `test_plan · Shared.xctestplan`. \(Self.unknown)
            - `A/test2`: failed in `test_plan · Shared.xctestplan` ("failed"), then passed in `test_plan · Shared.xctestplan`. \(Self.unknown)
            """)
    }

    /// A root inside another, as `/var/x` in `/private/var/x`, never cuts the longer one, in whichever order they come.
    @Test func theLongerRootIsScrubbedFirst() {
        #expect(EvidencePack.scrubbed("see /var/x/A.swift and /private/var/x/B.swift", roots: ["/var/x", "/private/var/x"]) == "see A.swift and B.swift")
    }

    /// A scope a group shares is scrubbed as every other text in the block.
    @Test func aSharedScopeHoldingAPathIsScrubbed() async throws {
        let project = Project.temporary()
        let scope = "test_plan · \(project.root.path)/App.xctestplan"
        let text = try #require(await Self.pack(try Self.input([Self.entry("A/test1", redIn: scope, greenIn: scope), Self.entry("A/test2", redIn: scope, greenIn: scope)]), project: project))
        #expect(text.block.contains("- 2 tests failed, then passed, in `test_plan · App.xctestplan`:"), "\(text.block)")
        #expect(!text.block.contains(project.root.path))
    }

    /// An export of `tests`' snapshot images, as `xcresulttool export attachments` writes it: each test's reference,
    /// failure and difference, and a manifest naming each by its test. Each call to the bundle's export gets a copy.
    static func snapshotExport(_ tests: [String], in root: URL) throws -> @Sendable () -> URL {
        let fixture = root.appending(path: "fixture")
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        var manifest: [String] = []
        for (number, test) in tests.enumerated() {
            let names = ["reference", "failure", "difference"].enumerated().map { ("\(number)-\($0.offset)", "\($0.element)_\($0.offset)_U.png") }
            for (file, _) in names { try png.write(to: fixture.appending(path: file)) }
            manifest.append(#"{"testIdentifier":"\#(test)","attachments":["# + names.map { #"{"exportedFileName":"\#($0.0)","suggestedHumanReadableName":"\#($0.1)"}"# }.joined(separator: ",") + "]}")
        }
        try Data("[\(manifest.joined(separator: ","))]".utf8).write(to: fixture.appending(path: "manifest.json"))
        return {
            let copy = root.appending(path: "export-\(UUID().uuidString)")
            #expect(throws: Never.self) { try FileManager.default.copyItem(at: fixture, to: copy) }
            return copy
        }
    }

    /// The evidence for `tests`, each red in the bundle at `bundle` and green, read through `runner`.
    static func packReading(_ tests: [String], bundle: URL, export: @escaping @Sendable () -> URL, runner: any CommandRunning, project: Project = .temporary()) async throws -> EvidencePack.Text {
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        return try #require(await pack(try input(tests.map { entry(String($0.dropLast(2)), bundle: bundle.path) }), project: project) {
            ResultBundle(path: $0, runner: runner, exportFolder: export)
        })
    }

    /// A folder of its own for one test's bundles and exports.
    static func scratch() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "xcrew-tests-\(UUID().uuidString)")
    }

    /// What each of `runner`'s `xcresulttool <command>` calls named by `--test-id`.
    static func asked(_ runner: RecordingRunner, _ command: String) -> [String] {
        runner.asked.filter { $0.hasPrefix("xcrun xcresulttool \(command)") }.compactMap { $0.components(separatedBy: " --test-id ").last?.components(separatedBy: " ").first }
    }

    /// Twelve tests of one suite, red in one run, are read from one export of their suite, each keeping its own images;
    /// with images found, no test's activities are read.
    @Test func testsSharingABundlesSuiteExportItOnce() async throws {
        let root = Self.scratch()
        let tests = (1...12).map { "CartTests/testCart\($0)()" }
        let runner = RecordingRunner(FakeRunner())
        let text = try await Self.packReading(tests, bundle: root.appending(path: "test_sim_1.xcresult"), export: try Self.snapshotExport(tests, in: root), runner: runner)
        #expect(Self.asked(runner, "export attachments") == ["CartTests"], "\(runner.asked)")
        #expect(Self.asked(runner, "get test-results activities").isEmpty, "\(runner.asked)")
        #expect(text.block.components(separatedBy: "Images from its failing run: attached below.").count == 13, "\(text.block)")
        for test in (1...12).map({ "testCart\($0)" }) { #expect(text.attach?.contains("CartTests/\(test)/reference_0_U.png") == true, "\(test)") }
    }

    /// The images kept count against the image cache's budget as `look`'s do: the run's size is recorded once they're
    /// kept, 432 bytes for twelve tests' three images of the PNG header's 12 bytes.
    @Test func aSuitesKeptImagesAreRecordedForTheBudget() async throws {
        let root = Self.scratch()
        let tests = (1...12).map { "CartTests/testCart\($0)()" }
        let project = Project.temporary()
        _ = try await Self.packReading(tests, bundle: root.appending(path: "test_sim_1.xcresult"), export: try Self.snapshotExport(tests, in: root), runner: RecordingRunner(FakeRunner()), project: project)
        #expect(try String(contentsOf: project.root.appending(path: "home/Library/Caches/xcrew/images/test_sim_1/\(FailureImages.sizeRecord)"), encoding: .utf8) == "432")
    }

    /// Twelve tests of one suite with no images of their own: one export, then each test's activities, for its screen.
    @Test func twelveTestsWithoutImagesReadOneExportAndTheirActivities() async throws {
        let root = Self.scratch()
        let tests = (1...12).map { "CartTests/testCart\($0)()" }
        let runner = RecordingRunner(FakeRunner())
        _ = try await Self.packReading(tests, bundle: root.appending(path: "test_sim_1.xcresult"), export: try Self.snapshotExport([], in: root), runner: runner)
        #expect(Self.asked(runner, "export attachments") == ["CartTests"], "\(runner.asked)")
        #expect(Self.asked(runner, "get test-results activities").sorted() == tests.sorted(), "\(runner.asked)")
    }

    /// Tests of three suites of one run are read from three exports, one a suite, and a suite's lone test from its own.
    @Test func suitesOfOneBundleExportOnceEach() async throws {
        let root = Self.scratch()
        let tests = ["CartTests/testA()", "StoreTests/testB()", "CartTests/testC()", "ProfileTests/testD()", "StoreTests/testE()"]
        let runner = RecordingRunner(FakeRunner())
        _ = try await Self.packReading(tests, bundle: root.appending(path: "test_sim_1.xcresult"), export: try Self.snapshotExport(tests, in: root), runner: runner)
        #expect(Self.asked(runner, "export attachments").sorted() == ["CartTests", "ProfileTests/testD()", "StoreTests"], "\(runner.asked)")
    }

    /// A test whose export holds no images of its own reads its activities, for its screen at the failure, and only it.
    @Test func aTestWithoutImagesReadsItsActivities() async throws {
        let root = Self.scratch()
        let runner = RecordingRunner(FakeRunner())
        _ = try await Self.packReading(["CartTests/testA()", "CartTests/testPlain()"], bundle: root.appending(path: "test_sim_1.xcresult"), export: try Self.snapshotExport(["CartTests/testA()"], in: root), runner: runner)
        #expect(Self.asked(runner, "get test-results activities") == ["CartTests/testPlain()"], "\(runner.asked)")
        #expect(Self.asked(runner, "export attachments").count == 1)
    }

    /// A nested Swift Testing suite's test is read from its outermost suite's export, which holds it.
    @Test func aNestedSuitesTestIsReadFromItsOutermostSuite() async throws {
        let root = Self.scratch()
        let tests = ["Outer/Inner/four()", "Outer/five()"]
        let runner = RecordingRunner(FakeRunner())
        let text = try await Self.packReading(tests, bundle: root.appending(path: "test_sim_1.xcresult"), export: try Self.snapshotExport(tests, in: root), runner: runner)
        #expect(Self.asked(runner, "export attachments") == ["Outer"], "\(runner.asked)")
        #expect(text.block.components(separatedBy: "Images from its failing run: attached below.").count == 3, "\(text.block)")
    }

    /// An export that wrote no manifest, as a failed one, can't name each test's files: each test is read alone.
    @Test func anExportWithoutAManifestReadsEachTestAlone() async throws {
        let root = Self.scratch()
        let runner = RecordingRunner(FakeRunner())
        let empty: @Sendable () -> URL = { root.appending(path: "export-\(UUID().uuidString)") }
        _ = try await Self.packReading(["CartTests/testA()", "CartTests/testB()"], bundle: root.appending(path: "test_sim_1.xcresult"), export: empty, runner: runner)
        let exports = Self.asked(runner, "export attachments")
        #expect(exports.first == "CartTests" && exports.dropFirst().sorted() == ["CartTests/testA()", "CartTests/testB()"], "\(runner.asked)")
    }

    /// A test the suite's manifest doesn't name has nothing in it to keep, and isn't exported again.
    @Test func aTestTheManifestDoesntNameIsntExportedAgain() async throws {
        let root = Self.scratch()
        let runner = RecordingRunner(FakeRunner())
        let text = try await Self.packReading(["CartTests/testA()", "CartTests/testUnnamed()"], bundle: root.appending(path: "test_sim_1.xcresult"), export: try Self.snapshotExport(["CartTests/testA()"], in: root), runner: runner)
        #expect(Self.asked(runner, "export attachments") == ["CartTests"], "\(runner.asked)")
        #expect(text.block.hasSuffix("\n  - `CartTests/testUnnamed` (\"failed\")."), "\(text.block)")
    }

    /// One test the ledger spells two ways is one test: exported once, and both its lines name its images.
    @Test func aTestSpelledTwoWaysIsReadOnce() async throws {
        let root = Self.scratch()
        let bundle = root.appending(path: "test_sim_1.xcresult")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let export = try Self.snapshotExport(["CartTests/testA()"], in: root)
        let runner = RecordingRunner(FakeRunner())
        let text = try #require(await Self.pack(try Self.input([Self.entry("CartTests/testA", bundle: bundle.path), Self.entry("CartTests/testA()", bundle: bundle.path)])) {
            ResultBundle(path: $0, runner: runner, exportFolder: export)
        })
        #expect(Self.asked(runner, "export attachments") == ["CartTests/testA()"], "\(runner.asked)")
        #expect(text.block.components(separatedBy: "Images from its failing run: attached below.").count == 3, "\(text.block)")
        #expect(text.attach?.components(separatedBy: "reference_0_U.png").count == 2, "\(text.attach ?? "")")
    }

    /// A lone test whose export wrote files but no manifest still reads its activities, for its screen at the failure;
    /// one whose export wrote nothing, as a failed one, has no screen to find and reads none.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func aLoneTestWithoutAManifestLooksForItsScreenInItsFiles(wroteFiles: Bool) async throws {
        let root = Self.scratch()
        let runner = RecordingRunner(FakeRunner())
        let export: @Sendable () -> URL = {
            let folder = root.appending(path: "export-\(UUID().uuidString)")
            if wroteFiles {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? Data("movie".utf8).write(to: folder.appending(path: "00000000-0000-0000-0000-000000000001.mp4"))
            }
            return folder
        }
        _ = try await Self.packReading(["CartTests/testA()"], bundle: root.appending(path: "test_sim_1.xcresult"), export: export, runner: runner)
        #expect(Self.asked(runner, "get test-results activities") == (wroteFiles ? ["CartTests/testA()"] : []), "\(runner.asked)")
    }

    /// Tests with no suite, top-level Swift Testing functions, are each exported by their own id, never by an empty one.
    @Test func testsWithoutASuiteAreExportedOneByOne() async throws {
        let root = Self.scratch()
        let bundle = root.appending(path: "test_sim_1.xcresult")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let runner = RecordingRunner(FakeRunner())
        let export = try Self.snapshotExport([], in: root)
        _ = await Self.pack(try Self.input([Self.entry("seededFailure()", bundle: bundle.path), Self.entry("otherFailure()", bundle: bundle.path)])) {
            ResultBundle(path: $0, runner: runner, exportFolder: export)
        }
        #expect(Self.asked(runner, "export attachments").sorted() == ["otherFailure()", "seededFailure()"], "\(runner.asked)")
    }

    /// Work run in order runs side by side, never more than its limit at once: each item waits a moment for another to
    /// run beside it, which work run one at a time never sees.
    @Test func inOrderRunsSideBySideWithinItsLimit() async {
        let meeting = Meeting()
        let answers = await EvidencePack.inOrder(Array(1...12), atOnce: 2) { number in
            await meeting.arrive()
            return number * 10
        }
        #expect(answers == [10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120])
        #expect(await meeting.met)
        #expect(await meeting.mostAtOnce == 2)
    }

    /// Exports of several suites and the reads each starts stay, together, within the one limit.
    @Test func suitesAndTheirReadsShareOneLimit() async throws {
        let root = Self.scratch()
        let tests = (1...3).flatMap { suite in (1...4).map { "Suite\(suite)/test\($0)()" } }
        let runner = SlowRunner()
        _ = try await Self.packReading(tests, bundle: root.appending(path: "test_sim_1.xcresult"), export: try Self.snapshotExport([], in: root), runner: runner)
        #expect(runner.most <= 4, "\(runner.most)")
    }

    /// Tests red in two runs keep each run's images: each bundle is exported for its own tests.
    @Test func testsOfTwoBundlesKeepEachBundlesImages() async throws {
        let root = Self.scratch()
        let (first, second) = (root.appending(path: "test_sim_1.xcresult"), root.appending(path: "test_sim_2.xcresult"))
        for bundle in [first, second] { try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true) }
        let export = try Self.snapshotExport(["CartTests/testA()", "CartTests/testB()"], in: root)
        let runner = RecordingRunner(FakeRunner())
        let text = try #require(await Self.pack(try Self.input([Self.entry("CartTests/testA", bundle: first.path), Self.entry("CartTests/testB", bundle: second.path)])) {
            ResultBundle(path: $0, runner: runner, exportFolder: export)
        })
        #expect(Set(runner.asked.filter { $0.hasPrefix("xcrun xcresulttool export attachments") }.map { $0.components(separatedBy: " --path ").last?.components(separatedBy: " ").first }) == [first.path, second.path], "\(runner.asked)")
        #expect(text.attach?.contains("test_sim_1/CartTests/testA/reference_0_U.png") == true, "\(text.attach ?? "")")
        #expect(text.attach?.contains("test_sim_2/CartTests/testB/reference_0_U.png") == true, "\(text.attach ?? "")")
    }
    /// A block of one still-red test whose message is `message`: `## Evidence`, `Still red:` and the test's line, 35
    /// bytes besides the message.
    static func block(of message: String) async throws -> EvidencePack.Text {
        try #require(await pack(try input([entry("A/t", message: message, green: false)])))
    }

    /// Past 65,536 bytes, a block GitHub may refuse as a pull request's body: the person is told, outside it.
    @Test func aBlockPastGitHubsLimitSaysSoOutsideIt() async throws {
        let text = try await Self.block(of: String(repeating: "x", count: 65_502))
        try #require(text.block.utf8.count == 65_537)
        #expect(text.said == "For you, not the PR: this block is 65537 characters, 65537 bytes in UTF-8, and GitHub may refuse it as a pull request's body: its API refuses one past 65536 characters (its error text; it doesn't say in what unit).")
        #expect(!text.block.contains("For you"))
    }

    /// A block of 65,536 bytes is within the limit, and nothing is said.
    @Test func aBlockAtTheLimitSaysNothing() async throws {
        let text = try await Self.block(of: String(repeating: "x", count: 65_501))
        try #require(text.block.utf8.count == 65_536)
        #expect(text.said == nil)
    }

    /// Bytes are counted, the unit that reaches the limit first: 33,000 two-byte letters are under it in characters
    /// and over it in bytes.
    @Test func bytesCountBeforeCharacters() async throws {
        let text = try await Self.block(of: String(repeating: "é", count: 33_000))
        #expect(text.said == "For you, not the PR: this block is 33035 characters, 66035 bytes in UTF-8, and GitHub may refuse it as a pull request's body: its API refuses one past 65536 characters (its error text; it doesn't say in what unit).")
    }
}


/// The ledger keeps a red run's result bundle, which the report names.
@Suite struct ReportBundleTests {
    @Test func aTestRunsReportNamesItsResultBundle() async {
        let output = #"{"schema":"mobilebuildmcp.output.test-result","didError":false,"data":{"summary":{"status":"SUCCEEDED"},"artifacts":{"xcresultPath":"~/runs/test_sim_1.xcresult"}}}"#
        let report = await Report.make(kind: .test, output: ToolOutput(text: output, server: .mobileBuildMCP), home: "/home", runner: FakeRunner())
        #expect(report.bundle == "/home/runs/test_sim_1.xcresult")
        let build = await Report.make(kind: .build, output: ToolOutput(text: output, server: .mobileBuildMCP), home: "/home", runner: FakeRunner())
        #expect(build.bundle == nil)
    }
}
