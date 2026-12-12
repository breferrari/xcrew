import Foundation
import Testing

@testable import XcrewCore
import XcrewTestSupport

/// The project card the mod saves and the session-start hook prints, by the rules the mod's own card followed when it
/// was sent with a conversation's first message: per folder and branch, dropped once its data is older than the history
/// is kept.
@Suite struct ProjectCardTests {
    static let now = Date(timeIntervalSince1970: 1_793_361_600)
    static let card = "Xcrew's notes on this project, from earlier runs:\n- Still red on feat/card: GreetingTests/testHello (test_sim · App)"

    func machine(environment: [String: String] = [:]) -> Machine {
        CheckContext.fake(project: .temporary(), environment: environment, now: Self.now).machine
    }

    func entry(folder: String = "/work/App", branch: String = "feat/card", age: TimeInterval = 2 * 3600, oldest: TimeInterval? = nil, text: String? = Self.card) -> ProjectCard.Entry {
        ProjectCard.Entry(folder: folder, branch: branch, updated: (Self.now.timeIntervalSince1970 - age) * 1000, oldest: oldest.map { (Self.now.timeIntervalSince1970 - $0) * 1000 }, text: text)
    }

    /// The card says when its data was written, so Claude reads it as the last recorded state, not a live one.
    @Test func theCardForThisFolderAndBranchSaysHowOldItIs() {
        let machine = machine()
        ProjectCard.save(entry(), on: machine)
        #expect(ProjectCard.text(folder: "/work/App", branch: "feat/card", on: machine) == "Xcrew's notes on this project, from earlier runs, as of the run 2 h ago:\n- Still red on feat/card: GreetingTests/testHello (test_sim · App)")
    }

    /// A card exactly five minutes old reads "5 min ago" whatever fraction of a millisecond its times carry: its age is
    /// counted in whole milliseconds, never a fraction short. At this `now`, `now - updated / 1000` in seconds came out
    /// 299.99999976 and read "4 min ago".
    @Test func aCardFiveMinutesOldReadsFiveMinutes() {
        let now = Date(timeIntervalSince1970: 1_793_789_956.271764)
        let machine = CheckContext.fake(project: .temporary(), now: now).machine
        ProjectCard.save(.init(folder: "/work/App", branch: "feat/card", updated: now.timeIntervalSince1970 * 1000 - 5 * 60_000, text: "Notes:\n- a"), on: machine)
        #expect(ProjectCard.text(folder: "/work/App", branch: "feat/card", on: machine) == "Notes, as of the run 5 min ago:\n- a")
    }

    /// At this `now`, in seconds, a card exactly the kept days old came out a fraction over them, and was dropped.
    @Test func aCardExactlyTheKeptDaysOldIsKept() {
        let now = Date(timeIntervalSince1970: 1_793_789_956.770523)
        let machine = CheckContext.fake(project: .temporary(), now: now).machine
        ProjectCard.save(.init(folder: "/work/App", branch: "feat/card", updated: now.timeIntervalSince1970 * 1000 - 14 * 86_400_000, text: "Notes:\n- a"), on: machine)
        #expect(ProjectCard.text(folder: "/work/App", branch: "feat/card", on: machine) == "Notes, as of the run 14 d ago:\n- a")
    }

    /// A card whose time no clock reaches, as a damaged file can hold, reads as one from just now.
    @Test func aCardDatedBeyondAnyClockReadsJustNow() {
        let machine = machine()
        ProjectCard.save(.init(folder: "/work/App", branch: "feat/card", updated: 1e19, text: "Notes:\n- a"), on: machine)
        #expect(ProjectCard.text(folder: "/work/App", branch: "feat/card", on: machine) == "Notes, as of the run just now:\n- a")
    }

    /// A branch switched since the last run must never show the old branch's red tests.
    @Test func anotherBranchOrFolderGetsNoCard() {
        let machine = machine()
        ProjectCard.save(entry(), on: machine)
        #expect(ProjectCard.text(folder: "/work/App", branch: "main", on: machine) == nil)
        #expect(ProjectCard.text(folder: "/work/Shop", branch: "feat/card", on: machine) == nil)
    }

    /// The mod's own rule: stale once more than the kept days old, 30 by default, and not a moment before.
    @Test func aCardOlderThanTheHistoryIsKeptIsDropped() {
        let machine = machine()
        ProjectCard.save(entry(age: 30 * 24 * 3600), on: machine)
        #expect(ProjectCard.text(folder: "/work/App", branch: "feat/card", on: machine)?.contains("as of the run 30 d ago") == true)
        ProjectCard.save(entry(age: 30 * 24 * 3600 + 60), on: machine)
        #expect(ProjectCard.text(folder: "/work/App", branch: "feat/card", on: machine) == nil)
    }

    /// A `cleanupPeriodDays` set to keep transcripts for good, as a huge number, keeps the card without overflowing.
    @Test func aHugeKeptAgeKeepsTheCard() {
        let machine = machine(environment: ["XCREW_KEPT_DAYS": "999999999999"])
        ProjectCard.save(entry(age: 400 * 24 * 3600), on: machine)
        #expect(ProjectCard.text(folder: "/work/App", branch: "feat/card", on: machine)?.contains("as of the run 400 d ago") == true)
    }

    /// Under a `cleanupPeriodDays` of 10, as the mod passes it, a card goes after 10 days.
    @Test func aCardIsKeptForTheDaysTheModPasses() {
        let machine = machine(environment: ["XCREW_KEPT_DAYS": "10"])
        ProjectCard.save(entry(age: 10 * 24 * 3600), on: machine)
        #expect(ProjectCard.text(folder: "/work/App", branch: "feat/card", on: machine)?.contains("as of the run 10 d ago") == true)
        ProjectCard.save(entry(age: 10 * 24 * 3600 + 60), on: machine)
        #expect(ProjectCard.text(folder: "/work/App", branch: "feat/card", on: machine) == nil)
    }

    /// A save with nothing to say clears what an earlier one said, and leaves the other folders' cards.
    @Test func aSaveWithoutTextClearsThatCardAlone() {
        let machine = machine()
        ProjectCard.save(entry(), on: machine)
        ProjectCard.save(entry(folder: "/work/Shop"), on: machine)
        ProjectCard.save(entry(text: nil), on: machine)
        #expect(ProjectCard.text(folder: "/work/App", branch: "feat/card", on: machine) == nil)
        #expect(ProjectCard.text(folder: "/work/Shop", branch: "feat/card", on: machine) != nil)
    }

    /// A newer xcrew may write a format this one can't read: it reads nothing and leaves the file alone.
    @Test func aNewerFormatIsIgnoredNotOverwritten() throws {
        let machine = machine()
        let file = ProjectCard.file(folder: "/work/App", branch: "feat/card", on: machine)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let newer = #"{"version":99,"folder":"/work/App","branch":"feat/card","updated":1793354400000,"text":"x"}"#
        try Data(newer.utf8).write(to: file)
        #expect(ProjectCard.text(folder: "/work/App", branch: "feat/card", on: machine) == nil)
        ProjectCard.save(entry(), on: machine)
        #expect(try String(contentsOf: file, encoding: .utf8) == newer)
    }

    @Test func unknownFieldsAreIgnored() throws {
        let machine = machine()
        let file = ProjectCard.file(folder: "/work/App", branch: "feat/card", on: machine)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"version":1,"extra":true,"folder":"/work/App","branch":"feat/card","updated":1793354400000,"text":"Notes:\n- a","later":[1]}"#.utf8).write(to: file)
        #expect(ProjectCard.text(folder: "/work/App", branch: "feat/card", on: machine) == "Notes, as of the run 2 h ago:\n- a")
    }

    /// Each card is a file of its own, so a save replaces only its own: two sessions saving at once can't lose the other's.
    @Test func eachCardIsAFileOfItsOwn() throws {
        let machine = machine()
        ProjectCard.save(entry(), on: machine)
        ProjectCard.save(entry(folder: "/work/Shop"), on: machine)
        try Data("not a card".utf8).write(to: ProjectCard.file(folder: "/work/Shop", branch: "feat/card", on: machine))
        #expect(ProjectCard.text(folder: "/work/App", branch: "feat/card", on: machine) != nil)
    }

    /// A card is dropped once its oldest line is older than the history is kept, as the mod drops each line by its own
    /// age; its first line still says how new its newest is.
    @Test func aCardWhoseOldestLineIsStaleIsDropped() {
        let machine = machine()
        ProjectCard.save(entry(age: 24 * 3600, oldest: 31 * 24 * 3600), on: machine)
        #expect(ProjectCard.text(folder: "/work/App", branch: "feat/card", on: machine) == nil)
        ProjectCard.save(entry(age: 24 * 3600, oldest: 29 * 24 * 3600), on: machine)
        #expect(ProjectCard.text(folder: "/work/App", branch: "feat/card", on: machine)?.contains("as of the run 1 d ago") == true)
    }

    /// The same key the mod's ledger uses: the branch, else the commit, else nothing outside git.
    @Test func theBranchKeyIsTheMods() {
        #expect(ProjectCard.branchKey(.branch("feat/card")) == "feat/card")
        #expect(ProjectCard.branchKey(.commit("0123456789abcdef")) == "commit 0123456789abcdef")
        #expect(ProjectCard.branchKey(nil) == "")
    }
}
