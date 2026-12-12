import Foundation
import Testing
@testable import XcrewCLI
import XcrewCore
import XcrewTestSupport

/// `xcrew worktree prune`: the plan unless `--confirm`; what it does is `WorktreePrune`'s, tested there.
struct WorktreeCommandTests {
    @Test func aVerbItDoesntKnowIsAUsageError() async {
        #expect(await Run("worktree").status == 64)
        #expect(await Run("worktree", "tidy").status == 64)
    }

    /// `remove` takes one path, and `--force` is remove's, for git.
    @Test func removeTakesOnePathAndForceIsItsAlone() async {
        #expect(await Run("worktree", "remove").status == 64)
        #expect(await Run("worktree", "remove", "a", "b").status == 64)
        #expect(await Run("worktree", "prune", "--force").status == 64)
    }

    @Test func outsideGitItSaysSoAndFails() async {
        let run = await Run("worktree", "prune")
        #expect(run.status == 1)
        #expect(run.text == "Not in a git repository: worktree prune cleans up after a repository's worktrees.")
    }

    /// With nothing left, the plan says so, and `--confirm` has nothing to do.
    @Test func withNothingLeftItSaysSo() async {
        let project = Project.temporary()
        let root = ProjectLayout.canonicalPath(project.root.path)
        let runner = FakeRunner(responses: [
            "git -C \(project.root.path) rev-parse --path-format=absolute --git-common-dir": .init(status: 0, stdout: project.root.path + "/.git\n"),
            "git -C \(project.root.path) worktree list --porcelain": FakeRunner.worktreeList(main: root, linked: []),
        ])
        for confirm in [false, true] {
            let run = await Run(argv: ["worktree", "prune"] + (confirm ? ["--confirm"] : []), context: .fake(runner, project: project))
            #expect(run.status == 0)
            #expect(run.text == "No gone worktree of this repository has anything xcrew made left. A gone folder no worktree of it names is the space command's to report.")
        }
    }
}
