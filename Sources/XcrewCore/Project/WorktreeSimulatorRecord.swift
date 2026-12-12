import Foundation

/// The simulators `setup --worktree` made, each by its id and the worktree it was made for, kept in the repository's
/// common git folder so every checkout reads the same one. The doctor names a simulator to delete only from here, never
/// by its name alone, which two clones of one folder name share.
public struct WorktreeSimulatorRecord: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public let udid: String
        /// The worktree's top folder, canonical (`ProjectLayout.canonical`), as `git worktree list` names it.
        public let worktree: String
    }

    public var entries: [Entry] = []

    /// Where the record sits in the repository's common git folder.
    static let path = "xcrew/worktree-simulators"

    /// The record's file for the repository `folder` is in; nil outside git.
    public static func file(for folder: URL, using runner: any CommandRunning) async -> URL? {
        await GitCommonFolder.file(path, for: folder, using: runner)
    }

    /// The record in `file`: one `udid<TAB>path` per line; none when it isn't there or can't be read.
    public static func read(_ file: URL) -> WorktreeSimulatorRecord {
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        return WorktreeSimulatorRecord(entries: text.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 1)
            return fields.count == 2 ? Entry(udid: String(fields[0]), worktree: String(fields[1])) : nil
        })
    }

    /// The simulators recorded as made for `worktree`.
    public func udids(for worktree: URL) -> Set<String> {
        let path = ProjectLayout.canonical(worktree)
        return Set(entries.filter { $0.worktree == path }.map(\.udid))
    }

    /// This record with `udid` made for `worktree`, in place of what it said of that id.
    public func adding(_ udid: String, for worktree: URL) -> WorktreeSimulatorRecord {
        WorktreeSimulatorRecord(entries: entries.filter { $0.udid != udid } + [Entry(udid: udid, worktree: ProjectLayout.canonical(worktree))])
    }

    /// This record without the simulators `udids`.
    public func removing(_ udids: Set<String>) -> WorktreeSimulatorRecord {
        WorktreeSimulatorRecord(entries: entries.filter { !udids.contains($0.udid) })
    }

    /// Writes the record whole or not at all.
    public func write(to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(entries.map { "\($0.udid)\t\($0.worktree)\n" }.joined().utf8).write(to: file, options: .atomic)
    }
}
