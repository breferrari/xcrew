import Foundation
import Testing
import XcrewCore

/// Real repositories for tests that need git's own answers, not a fake's.
public enum GitRepository {
    /// Runs git with nothing from this Mac's own config that could stop it: no signing, no hooks.
    public static func git(_ arguments: [String], in folder: URL) async -> Bool {
        let hermetic = ["-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", "-c", "user.name=t", "-c", "user.email=t@t"]
        return await SystemCommandRunner().run(["git", "-C", folder.path] + hermetic + arguments, stdin: nil).succeeded
    }

    /// A temporary folder holding a real repository, `main`, with one commit and an `ios` subfolder, and a linked
    /// worktree of it, `wt`; removed after `body`.
    public static func withWorktree<T>(_ body: (_ main: URL, _ worktree: URL) async throws -> T) async throws -> T {
        let folder = Project.temporary().root
        defer { try? FileManager.default.removeItem(at: folder) }
        let main = folder.appending(path: "main")
        try FileManager.default.createDirectory(at: main.appending(path: "ios"), withIntermediateDirectories: true)
        try Data().write(to: main.appending(path: "ios/README"))
        let worktree = folder.appending(path: "wt")
        try #require(await git(["init", "-q"], in: main))
        try #require(await git(["add", "."], in: main))
        try #require(await git(["commit", "-q", "-m", "init"], in: main))
        try #require(await git(["worktree", "add", "-q", worktree.path], in: main))
        return try await body(main, worktree)
    }
}
