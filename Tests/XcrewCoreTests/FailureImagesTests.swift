import Foundation
import Synchronization
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// A failed test's images: the attachments `xcresulttool export attachments` writes for it, kept under the CLI's cache
/// and named under the test, so Claude can Read them.
@Suite struct FailureImagesTests {
    /// The tests' own time, which the runs kept are dated against.
    static let now = Date(timeIntervalSince1970: 1_767_225_600)

    /// Past the cap the oldest runs' images go first, the newest staying whatever its size; within the kept days and the cap
    /// every run's stay.
    @Test func keptImagesPastTheCapLoseTheOldestRunsFirst() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "xcrew-images-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        for (index, bytes) in [40, 40, 40, 150].enumerated() {
            let run = folder.appending(path: "run\(index)/Suite/test")
            try FileManager.default.createDirectory(at: run, withIntermediateDirectories: true)
            try Data(count: bytes).write(to: run.appending(path: "shot.png"))
            try FileManager.default.setAttributes([.modificationDate: Self.now.addingTimeInterval(Double(index - 10) * 3_600)], ofItemAtPath: folder.appending(path: "run\(index)").path)
        }
        FailureImages.prune(in: folder, keepingAtMost: 1_000, keptDays: 30, now: Self.now)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["run0", "run1", "run2", "run3"])
        FailureImages.prune(in: folder, keepingAtMost: 200, keptDays: 30, now: Self.now)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["run2", "run3"])
        FailureImages.prune(in: folder, keepingAtMost: 100, keptDays: 30, now: Self.now)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["run3"])
    }

    /// Pruning reads each run's size as it was recorded when its images were kept, not by walking its files: a run that
    /// records 500 bytes counts as 500, whatever its files hold now.
    @Test func pruningReadsEachRunsRecordedSize() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "xcrew-images-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        for (index, recorded) in [500, 40].enumerated() {
            let run = folder.appending(path: "run\(index)")
            try FileManager.default.createDirectory(at: run.appending(path: "Suite/test"), withIntermediateDirectories: true)
            try Data(count: 40).write(to: run.appending(path: "Suite/test/shot.png"))
            try Data(String(recorded).utf8).write(to: run.appending(path: FailureImages.sizeRecord))
            try FileManager.default.setAttributes([.modificationDate: Self.now.addingTimeInterval(Double(index - 10) * 3_600)], ofItemAtPath: run.path)
        }
        FailureImages.prune(in: folder, keepingAtMost: 200, keptDays: 30, now: Self.now)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["run1"])
    }

    /// A run kept before sizes were recorded is measured once, and its size recorded, its age left as it was.
    @Test func aRunWithoutARecordIsMeasuredOnceAndKeepsItsAge() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "xcrew-images-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let run = folder.appending(path: "run0")
        try FileManager.default.createDirectory(at: run.appending(path: "Suite/test"), withIntermediateDirectories: true)
        try Data(count: 40).write(to: run.appending(path: "Suite/test/shot.png"))
        let written = Date(timeIntervalSince1970: 1_793_613_600)
        try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: run.path)
        FailureImages.prune(in: folder, keepingAtMost: 1_000, keptDays: 30, now: written.addingTimeInterval(3_600))
        #expect(try String(contentsOf: run.appending(path: FailureImages.sizeRecord), encoding: .utf8) == "40")
        #expect(try run.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == written)
    }

    /// Recording a run's size measures its files, its record left out, and leaves its folder's date, its age, as it was.
    @Test func recordingARunsSizeLeavesItsAge() throws {
        let run = FileManager.default.temporaryDirectory.appending(path: "xcrew-record-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: run) }
        try FileManager.default.createDirectory(at: run.appending(path: "Suite/test"), withIntermediateDirectories: true)
        try Data(count: 40).write(to: run.appending(path: "Suite/test/shot.png"))
        try Data("999".utf8).write(to: run.appending(path: FailureImages.sizeRecord))
        let written = Date(timeIntervalSince1970: 1_793_613_600)
        try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: run.path)
        #expect(FailureImages.record(run) == 40)
        #expect(try String(contentsOf: run.appending(path: FailureImages.sizeRecord), encoding: .utf8) == "40")
        #expect(try run.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == written)
    }

    static let bundle = "/runs/test_sim_1.xcresult"
    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13])
    static let failed = """
    🧪 Test

    Test Failures (1):

      ✗ CardTests / testCard(): failed - Snapshot does not match reference.
        /Users/dev/App/Tests/CardTests.swift:12

    ❌ 1 test failed, 0 passed, 0 skipped (⏱️ 3.1s)
    """

    /// One attachment as `manifest.json` lists it, and the bytes of its exported file.
    struct Attachment {
        let suggested: String
        let exported: String
        let bytes: Data
    }

    /// A cache folder, and an export folder holding what xcresulttool would write for `CardTests/testCard()`.
    static func export(_ attachments: [Attachment], test: String = "CardTests/testCard()") throws -> (cache: URL, bundle: ResultBundle, images: URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: "xcrew-tests-\(UUID().uuidString)")
        let export = root.appending(path: "export")
        try FileManager.default.createDirectory(at: export, withIntermediateDirectories: true)
        for attachment in attachments { try attachment.bytes.write(to: export.appending(path: attachment.exported)) }
        let listed = attachments.map { #"{"exportedFileName":"\#($0.exported)","isAssociatedWithFailure":false,"suggestedHumanReadableName":"\#($0.suggested)"}"# }
        try Data(#"[{"attachments":[\#(listed.joined(separator: ","))],"testIdentifier":"\#(test)"}]"#.utf8).write(to: export.appending(path: "manifest.json"))
        let cache = root.appending(path: "cache")
        let runner = FakeRunner(responses: [
            "xcrun xcresulttool export attachments --path \(bundle) --output-path \(export.path) --test-id \(test)": .init(status: 0),
        ])
        return (cache, ResultBundle(path: bundle, runner: runner, exportFolder: { export }), cache.appending(path: "images"))
    }

    static func kept(_ cache: URL, _ name: String) -> String {
        cache.appending(path: "images/test_sim_1/CardTests/testCard/\(name)").path
    }

    /// The run's size is recorded once the images are kept: three images of the PNG header's 12 bytes, 36.
    @Test func aFailedTestsImagesAreListedReferenceThenFailureThenDifference() async throws {
        // Swift Testing numbers each image 0, in no set order; the exported names carry no extension.
        let (cache, bundle, images) = try Self.export([
            Attachment(suggested: "difference_0_D.png", exported: "D", bytes: Self.png),
            Attachment(suggested: "failure_0_F.png", exported: "F", bytes: Self.png),
            Attachment(suggested: "reference_0_R.png", exported: "R", bytes: Self.png),
            Attachment(suggested: "Complete Issue Description.txt", exported: "I.txt", bytes: Data("Snapshot does not match".utf8)),
        ])
        let added = await FailureNotes.addingText(to: Self.failed, from: bundle, keepingImagesIn: images)
        #expect(added.contains("""
              ✗ CardTests / testCard(): failed - Snapshot does not match reference.
                /Users/dev/App/Tests/CardTests.swift:12
                  image: \(Self.kept(cache, "reference_0_R.png"))
                  image: \(Self.kept(cache, "failure_0_F.png"))
                  image: \(Self.kept(cache, "difference_0_D.png"))

            """), "\(added)")
        #expect(FileManager.default.contents(atPath: Self.kept(cache, "difference_0_D.png")) == Self.png)
        #expect(!added.contains("Complete Issue Description"))
        #expect(try String(contentsOf: cache.appending(path: "images/test_sim_1/\(FailureImages.sizeRecord)"), encoding: .utf8) == "36")
    }

    @Test func iOSSnapshotTestCaseNamesSortTheSameWay() async throws {
        let (cache, bundle, images) = try Self.export([
            Attachment(suggested: "Diffed Image_2_U.png", exported: "3.png", bytes: Self.png),
            Attachment(suggested: "Reference Image_0_U.png", exported: "1.png", bytes: Self.png),
            Attachment(suggested: "Failed Image_1_U.png", exported: "2.png", bytes: Self.png),
        ])
        let added = await FailureNotes.addingText(to: Self.failed, from: bundle, keepingImagesIn: images)
        let listed = added.components(separatedBy: "\n").filter { $0.contains("image: ") }
        #expect(listed == ["Reference Image_0_U.png", "Failed Image_1_U.png", "Diffed Image_2_U.png"].map { "      image: \(Self.kept(cache, $0))" })
    }

    /// The suggested name or the file's content says it's an image; the exported file's extension never does.
    @Test func anImageIsKnownByItsNameOrContentNeverItsExportedExtension() async throws {
        let (cache, bundle, images) = try Self.export([
            Attachment(suggested: "screen", exported: "A", bytes: Self.png),
            Attachment(suggested: "photo.jpg", exported: "B", bytes: Data("not a JPEG's bytes".utf8)),
            Attachment(suggested: "log.txt", exported: "C.png", bytes: Data("plain text".utf8)),
        ])
        let added = await FailureNotes.addingText(to: Self.failed, from: bundle, keepingImagesIn: images)
        let listed = added.components(separatedBy: "\n").filter { $0.contains("image: ") }
        // One with no extension in its name gets the one its content says, so Read opens it as an image. Images that
        // are neither reference, failure nor difference keep the order they were attached in.
        #expect(listed == ["      image: \(Self.kept(cache, "screen.png"))", "      image: \(Self.kept(cache, "photo.jpg"))"], "\(added)")
    }

    @Test func pastThreeImagesTheRestAreCountedWithTheirFolder() async throws {
        let (cache, bundle, images) = try Self.export((1...5).map { Attachment(suggested: "Screenshot \($0).png", exported: "\($0)", bytes: Self.png) })
        let added = await FailureNotes.addingText(to: Self.failed, from: bundle, keepingImagesIn: images)
        #expect(added.components(separatedBy: "\n").count { $0.contains("image: ") } == 3)
        #expect(added.contains("      and 2 more images in \(cache.appending(path: "images/test_sim_1/CardTests/testCard").path)\n"), "\(added)")
    }

    @Test func aFailureWithoutImagesAddsNothing() async throws {
        let (_, bundle, images) = try Self.export([Attachment(suggested: "Complete Issue Description.txt", exported: "I.txt", bytes: Data("failed".utf8))])
        #expect(await FailureNotes.addingText(to: Self.failed, from: bundle, keepingImagesIn: images) == Self.failed)
    }

    /// A run's images are kept for the kept days, 30 by default, then go with the next lookup.
    @Test func imagesOlderThanTheKeptDaysAreRemoved() async throws {
        let (cache, bundle, images) = try Self.export([Attachment(suggested: "reference_0_R.png", exported: "R", bytes: Self.png)])
        let old = images.appending(path: "old_run"), fresh = images.appending(path: "fresh_run")
        for folder in [old, fresh] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-31 * 24 * 3600)], ofItemAtPath: old.path)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-29 * 24 * 3600)], ofItemAtPath: fresh.path)
        _ = await FailureNotes.addingText(to: Self.failed, from: bundle, keepingImagesIn: images)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: fresh.path))
        #expect(FileManager.default.fileExists(atPath: Self.kept(cache, "reference_0_R.png")))
    }

    /// Under a `cleanupPeriodDays` of 10, as the mod passes it, a run's images go after 10 days.
    @Test func imagesAreKeptForTheDaysTheModPasses() throws {
        let images = Project.temporary().root.appending(path: "images")
        let old = images.appending(path: "old_run"), fresh = images.appending(path: "fresh_run")
        for folder in [old, fresh] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-11 * 24 * 3600)], ofItemAtPath: old.path)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-9 * 24 * 3600)], ofItemAtPath: fresh.path)
        FailureImages.prune(in: images, keptDays: 10, now: .now)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: fresh.path))
    }

    /// A test repeated with `-test-iterations` attaches a reference, a failure and a difference each run: the three
    /// listed are one run's, not three references.
    @Test func aRepeatedTestListsOneRunsReferenceFailureAndDifference() async throws {
        let (cache, bundle, images) = try Self.export(["A", "B"].flatMap { run in
            ["reference_0", "failure_1", "difference_2"].map { Attachment(suggested: "\($0)_\(run).png", exported: "\($0)\(run)", bytes: Self.png) }
        })
        let added = await FailureNotes.addingText(to: Self.failed, from: bundle, keepingImagesIn: images)
        let listed = added.components(separatedBy: "\n").filter { $0.contains("image: ") }
        #expect(listed == ["reference_0_A.png", "failure_1_A.png", "difference_2_A.png"].map { "      image: \(Self.kept(cache, $0))" }, "\(added)")
        #expect(added.contains("      and 3 more images in "))
    }

    /// Claude's Read shows PNG, JPEG, GIF and WebP; an image in another format isn't listed as one to Read.
    @Test func onlyFormatsReadShowsAreListed() async throws {
        let heic = Data([0, 0, 0, 24]) + Data("ftypheic".utf8) + Data(count: 4)
        let (cache, bundle, images) = try Self.export([
            Attachment(suggested: "Screenshot", exported: "H", bytes: heic),
            Attachment(suggested: "scan.tiff", exported: "T", bytes: Data([0x49, 0x49, 0x2A, 0x00])),
            Attachment(suggested: "Screenshot 2", exported: "P", bytes: Self.png),
        ])
        let added = await FailureNotes.addingText(to: Self.failed, from: bundle, keepingImagesIn: images)
        #expect(added.components(separatedBy: "\n").filter { $0.contains("image: ") } == ["      image: \(Self.kept(cache, "Screenshot 2.png"))"], "\(added)")
    }

    /// Records each command it's asked to run, and answers none.
    final class RecordingRunner: CommandRunning {
        let calls = Mutex<[String]>([])
        func run(_ argv: [String], stdin: Data?) async -> CommandResult {
            calls.withLock { $0.append(argv.joined(separator: " ")) }
            return .notFound
        }
        func which(_ name: String) -> String? { nil }
    }

    /// A crash's log is read from the export of the failure's own attachments, not every attachment the test made:
    /// that one is small, and holds the failure's crash log alone.
    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aCrashedTestsLogComesFromItsFailuresOwnAttachments() async throws {
        let runner = RecordingRunner()
        let bundle = ResultBundle(path: Self.bundle, runner: runner)
        _ = await FailureNotes.addingText(to: try Raw.text("timing"), from: bundle, keepingImagesIn: URL(fileURLWithPath: "/nonexistent/images"))
        let exports = runner.calls.withLock { $0 }.filter { $0.contains("export attachments") && $0.contains("--test-id CrashTests/testOutOfRange()") }
        #expect(exports.count == 2, "\(exports)")
        #expect(exports.contains { $0.hasSuffix("--only-failures") }, "\(exports)")
    }

    /// A late test the text doesn't place is looked up for its location among many it does.
    @Test func aLateFailureTheTextDoesntPlaceStillGetsItsLocation() async {
        let located = (1...11).map { "  ✗ Suite / test_\($0)(): failed\n    /Users/dev/App/Tests/Suite.swift:\($0)\n" }.joined(separator: "\n")
        let text = "🧪 Test\n\nTest Failures (12):\n\n\(located)\n  ✗ Suite / test_late(): failed\n\n❌ 12 tests failed, 0 passed, 0 skipped (⏱️ 1.0s)"
        let runner = RecordingRunner()
        _ = await FailureNotes.addingText(to: text, from: ResultBundle(path: Self.bundle, runner: runner), keepingImagesIn: URL(fileURLWithPath: "/nonexistent/images"))
        #expect(runner.calls.withLock { $0 }.contains("xcrun xcresulttool get test-results test-details --test-id Suite/test_late() --path \(Self.bundle) --compact"))
    }

    /// Every failed test the text doesn't place is looked up, however many failed.
    @Test func everyFailureTheTextDoesntPlaceIsLookedUp() async {
        let failures = (1...12).map { "  ✗ Suite / test_\($0)(): failed" }.joined(separator: "\n")
        let text = "🧪 Test\n\nTest Failures (12):\n\n\(failures)\n\n❌ 12 tests failed, 0 passed, 0 skipped (⏱️ 1.0s)"
        let runner = RecordingRunner()
        _ = await FailureNotes.addingText(to: text, from: ResultBundle(path: Self.bundle, runner: runner), keepingImagesIn: URL(fileURLWithPath: "/nonexistent/images"))
        let looked = runner.calls.withLock { $0 }.filter { $0.contains("test-details") }
        #expect(Set(looked).count == 12, "\(looked)")
    }

    /// Every skipped test the text leaves out is added from the bundle, however many.
    @Test func everySkippedTestTheTextLeavesOutIsAdded() async {
        let nodes = (1...12).map { #"{"nodeType":"Test Case","nodeIdentifier":"Suite/test_\#($0)()","name":"test_\#($0)()","result":"Skipped"}"# }.joined(separator: ",")
        let runner = FakeRunner(responses: ["xcrun xcresulttool get test-results tests --path \(Self.bundle) --compact": .init(status: 0, stdout: #"{"testNodes":[\#(nodes)]}"#)])
        let text = "🧪 Test\n\nTest Results:\n  ✅ Other / test_ok() (0.001s)\n\n✅ 1 test passed, 0 failed, 12 skipped (⏱️ 1.0s)"
        let added = await FailureNotes.addingText(to: text, from: ResultBundle(path: Self.bundle, runner: runner))
        #expect((1...12).allSatisfy { added.contains("⏭️ Suite/test_\($0)()") }, "\(added)")
    }

    /// The failures pane shows the same paths under the test.
    @Test func theFailureCarriesItsImagesForThePane() async throws {
        let (cache, bundle, images) = try Self.export((1...4).map { Attachment(suggested: "Screenshot \($0).png", exported: "\($0)", bytes: Self.png) })
        let added = try #require(await FailureNotes.adding(to: MobileText(Self.failed), from: bundle, keepingImagesIn: (images, Date(), 30), cli: .bare))
        let failures = Report.attaching(added.images, to: ToolOutput(added.text, isError: false).failures)
        let withImages = try #require(failures.first)
        #expect(withImages.images == (1...3).map { Self.kept(cache, "Screenshot \($0).png") })
        #expect(withImages.moreImages == "and 1 more image in \(cache.appending(path: "images/test_sim_1/CardTests/testCard").path)")
    }

    /// A failure listed under the name the text gives it has the images kept under the bundle's id for that name, as a
    /// nested suite's test the text keeps, `Inner/attaches`, has those kept under `Outer/Inner/attaches`.
    @Test func aFailureHasTheImagesKeptUnderTheBundlesIDForIt() {
        let images = [TestID(xcresultID: "Outer/Inner/attaches()"): FailureImages(paths: ["/run/Outer/Inner-attaches/screen.png"], folder: "/run/Outer/Inner-attaches")]
        let failures = [ToolOutput.Failure(title: "Inner/attaches", message: "", isTest: true)]
        #expect(Report.attaching(images, to: failures, resolutions: [TestID(suite: "Inner", name: "attaches"): .found(TestID(xcresultID: "Outer/Inner/attaches()"))]).map(\.images) == [["/run/Outer/Inner-attaches/screen.png"]])
    }
}
