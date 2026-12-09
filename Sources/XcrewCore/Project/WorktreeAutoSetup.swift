import Foundation

/// What a linked worktree's automatic setup, run by the server's launcher and at a session's start, may do: only ever
/// with the main checkout's config as xcrew wrote it, and only to a worktree with no config, or with the launcher's copy
/// still as xcrew wrote it (docs/findings.md, *Profiles without a restart*).
public enum WorktreeAutoSetup {
    public enum Step: Equatable, Sendable {
        /// The worktree has no config: the main checkout's is copied.
        case copy
        /// The worktree has the launcher's copy, unedited: it's written again from the main checkout's, with simulators
        /// of its own.
        case giveSimulators
    }

    /// The step for `worktree`, whose main checkout's folder is `main`; nil when there's nothing it may do.
    public static func step(worktree: Project, main: Project) -> Step? {
        guard main.hasMobileBuildMCPConfig, ConfigWriter.keeping(main) == nil else { return nil }
        guard worktree.hasMobileBuildMCPConfig else { return .copy }
        guard worktree.isLaunchersCopy, ConfigWriter.keeping(worktree) == nil else { return nil }
        return .giveSimulators
    }
}
