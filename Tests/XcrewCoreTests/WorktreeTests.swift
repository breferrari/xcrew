import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// A linked git worktree, as `git worktree add` or Claude Code's `--worktree` makes one, and the config it can take
/// from its main checkout.
@Suite struct WorktreeTests {
    @Test func aWorktreeKnowsItsMainCheckout() async throws {
        try await GitRepository.withWorktree { main, worktree in
            let found = await Worktree.mainCheckout(of: Project(root: worktree), using: SystemCommandRunner())
            #expect(found.map(ProjectLayout.canonical) == ProjectLayout.canonical(main))
            #expect(await Worktree.mainCheckout(of: Project(root: main), using: SystemCommandRunner()) == nil)
        }
        #expect(await Worktree.mainCheckout(of: Project.temporary(), using: SystemCommandRunner()) == nil)
    }

    /// A project a folder down in its repository, as an app in a monorepo: its main checkout is the same folder there.
    @Test func aProjectInASubfolderFindsTheSameSubfolder() async throws {
        try await GitRepository.withWorktree { main, worktree in
            let found = await Worktree.mainCheckout(of: Project(root: worktree.appending(path: "ios")), using: SystemCommandRunner())
            #expect(found.map(ProjectLayout.canonical) == ProjectLayout.canonical(main.appending(path: "ios")))
        }
    }

    /// A bare repository kept in `.git`, with its worktrees beside it, has no main checkout to take a config from.
    @Test func aBareRepositorysWorktreeHasNone() async throws {
        try await GitRepository.withWorktree { main, _ in
            let project = main.deletingLastPathComponent().appending(path: "bare")
            #expect(await GitRepository.git(["clone", "-q", "--bare", main.path, project.appending(path: ".git").path], in: main))
            #expect(await GitRepository.git(["worktree", "add", "-q", project.appending(path: "feature").path], in: project.appending(path: ".git")))
            #expect(await Worktree.mainCheckout(of: Project(root: project.appending(path: "feature")), using: SystemCommandRunner()) == nil)
        }
    }

    /// The main checkout's config as the worktree takes it: a path inside the main checkout is written from the root,
    /// so it reaches the worktree's own; a DerivedData outside it is left out, so the two don't build into one; a path
    /// already written from the root stays as it is. A comment after a value doesn't hide it.
    @Test func theConfigTakesPathsToTheWorktree() {
        let main = URL(fileURLWithPath: "/work/App")
        let yaml = """
            schemaVersion: 1
            sessionDefaultsProfiles:
              unit:
                projectPath: '/work/App/App.xcodeproj'
                scheme: 'App'
                derivedDataPath: '/Users/someone/DerivedData/App' # shared
              app:
                workspacePath: "/work/App/App.xcworkspace"
                derivedDataPath: /work/App/DerivedData
              ui:
                projectPath: 'App.xcodeproj'
            activeSessionDefaultsProfile: unit

            """
        let (taken, leftOut) = Worktree.config(from: yaml, main: main)
        #expect(taken == """
            schemaVersion: 1
            sessionDefaultsProfiles:
              unit:
                projectPath: './App.xcodeproj'
                scheme: 'App'
              app:
                workspacePath: './App.xcworkspace'
                derivedDataPath: './DerivedData'
              ui:
                projectPath: 'App.xcodeproj'
            activeSessionDefaultsProfile: unit

            """)
        #expect(leftOut.map(\.key) == ["derivedDataPath"])
        #expect(leftOut.map(\.path) == ["/Users/someone/DerivedData/App"])
    }

    /// A main checkout whose config names no scheme, as one MobileBuildMCP wrote itself, has nothing to copy.
    @Test func aMainConfigWithoutASchemeIsNotOffered() async {
        let main = Project.temporary(containing: ["App.xcodeproj"])
        main.write("schemaVersion: 1\nsessionDefaults:\n  projectPath: ./App.xcodeproj\n", to: ".mobilebuildmcp/config.yaml")
        let worktree = Project.temporary(containing: ["App.xcodeproj"])
        var runner = FakeRunner()
        runner.linkWorktree(worktree, to: main)
        #expect(await Worktree.takesMainConfig(worktree, using: runner) == false)
        main.write("schemaVersion: 1\nsessionDefaultsProfiles:\n  unit:\n    projectPath: 'App.xcodeproj'\n    scheme: 'App'\nactiveSessionDefaultsProfile: unit\n", to: ".mobilebuildmcp/config.yaml")
        #expect(await Worktree.takesMainConfig(worktree, using: runner))
    }

    /// What automatic setup may do, by the main checkout's config and the worktree's: only with xcrew's unedited main
    /// config, and only to no config or the launcher's unedited copy.
    @Test(arguments: [
        ("xcrew's", "none", WorktreeAutoSetup.Step?.some(.copy)),
        ("xcrew's", "launcher's copy", .some(.giveSimulators)),
        ("xcrew's", "launcher's copy, edited", nil),
        ("xcrew's", "launcher's mark, no config yet", .some(.copy)),
        ("xcrew's", "setup's", nil),
        ("edited", "none", nil),
        ("someone else's", "none", nil),
        ("none", "none", nil),
    ])
    func automaticSetupActsOnlyOnXcrewsOwn(_ mainState: String, _ worktreeState: String, step: WorktreeAutoSetup.Step?) throws {
        let config = "schemaVersion: 1\n"
        let main = Project.temporary(containing: ["App.xcodeproj"])
        switch mainState {
        case "xcrew's": _ = try ConfigWriter.write(config, to: main, now: Date())
        case "edited":
            _ = try ConfigWriter.write(config, to: main, now: Date())
            main.write(config + "# mine\n", to: ".mobilebuildmcp/config.yaml")
        case "someone else's": main.write(config, to: ".mobilebuildmcp/config.yaml")
        default: break
        }
        let worktree = Project.temporary(containing: ["App.xcodeproj"])
        if worktreeState == "launcher's mark, no config yet" {
            worktree.write("", to: ".mobilebuildmcp/.xcrew-copied")
        } else if worktreeState != "none" {
            _ = try ConfigWriter.write(config, to: worktree, now: Date())
            if worktreeState.hasPrefix("launcher's") { worktree.write("", to: ".mobilebuildmcp/.xcrew-copied") }
            if worktreeState.hasSuffix("edited") { worktree.write(config + "# mine\n", to: ".mobilebuildmcp/config.yaml") }
        }
        #expect(WorktreeAutoSetup.step(worktree: worktree, main: main) == step)
    }

    /// The launcher's copy is marked as it's written, the mark going down before the config, so a session's start that
    /// reads between the two finds no config and copies it itself, never a config without its mark.
    @Test func theLaunchersCopyIsMarkedAsItsWritten() throws {
        let main = Project.temporary(containing: ["App.xcodeproj"])
        _ = try ConfigWriter.write("schemaVersion: 1\n", to: main, now: Date())
        let worktree = Project.temporary(containing: ["App.xcodeproj"])
        _ = try ConfigWriter.write("schemaVersion: 1\n", to: worktree, copied: true, now: Date())
        #expect(WorktreeAutoSetup.step(worktree: worktree, main: main) == .giveSimulators)
    }

    /// Any write of the config by xcrew makes it no longer the launcher's copy.
    @Test func aConfigWrittenIsNoLongerTheLaunchersCopy() throws {
        let worktree = Project.temporary(containing: ["App.xcodeproj"])
        _ = try ConfigWriter.write("schemaVersion: 1\n", to: worktree, now: Date())
        worktree.write("", to: ".mobilebuildmcp/.xcrew-copied")
        _ = try ConfigWriter.write("schemaVersion: 1\n", to: worktree, now: Date())
        #expect(!FileManager.default.fileExists(atPath: worktree.copiedMarker.path))
    }
}
