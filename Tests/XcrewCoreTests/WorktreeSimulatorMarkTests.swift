import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// The simulator record marks the simulators setup made from the version that began marking, on a line of their own that
/// an older xcrew sharing the repository skips, so `worktree prune` deletes only those: a line without the mark may be a
/// simulator two clones came to share under the earlier lookup by name.
struct WorktreeSimulatorMarkTests {
    let file = Project.temporary().root.appending(path: "xcrew/worktree-simulators")

    @Test func aMadeSimulatorIsMarkedOnALineOfItsOwn() throws {
        try WorktreeSimulatorRecord().adding("U1", for: URL(fileURLWithPath: "/w/one"), made: true).adding("U2", for: URL(fileURLWithPath: "/w/two")).write(to: file)
        #expect(try String(contentsOf: file, encoding: .utf8) == "U1\t/w/one\nU2\t/w/two\nmade U1\n")
        #expect(WorktreeSimulatorRecord.read(file).entries == [.init(udid: "U1", worktree: "/w/one", made: true), .init(udid: "U2", worktree: "/w/two")])
    }

    /// A version before the mark reads a line as `udid<TAB>path` and skips any other, so the mark changes nothing it reads.
    @Test func anOlderXcrewReadsOnlyTheSimulatorLines() throws {
        try WorktreeSimulatorRecord().adding("U1", for: URL(fileURLWithPath: "/w/one"), made: true).write(to: file)
        let text = try String(contentsOf: file, encoding: .utf8)
        let older = text.split(separator: "\n").compactMap { line -> [String]? in
            let fields = line.split(separator: "\t", maxSplits: 1)
            return fields.count == 2 ? fields.map(String.init) : nil
        }
        #expect(older == [["U1", "/w/one"]])
    }

    /// A line written before the mark, or by an older xcrew since, isn't marked.
    @Test func aLineWithoutTheMarkIsntMade() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "U1\t/w/one\n".write(to: file, atomically: true, encoding: .utf8)
        #expect(WorktreeSimulatorRecord.read(file).entries == [.init(udid: "U1", worktree: "/w/one", made: false)])
    }

    @Test func removingASimulatorRemovesItsMark() throws {
        try WorktreeSimulatorRecord().adding("U1", for: URL(fileURLWithPath: "/w/one"), made: true).removing(["U1"]).write(to: file)
        #expect(try String(contentsOf: file, encoding: .utf8) == "")
    }

    /// Recorded again for another worktree, a simulator keeps the mark it had unless made again.
    @Test func recordingAgainKeepsTheMark() {
        let record = WorktreeSimulatorRecord().adding("U1", for: URL(fileURLWithPath: "/w/one"), made: true).adding("U1", for: URL(fileURLWithPath: "/w/moved"))
        #expect(record.entries == [.init(udid: "U1", worktree: "/w/moved", made: true)])
    }
}
