import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// How a note Claude reads names an xcrew command: by the launcher's full path.
@Suite struct CLICommandTests {
    private func machine(_ environment: [String: String]) -> Machine {
        Machine(environment: environment, home: URL(fileURLWithPath: "/nonexistent-home"), runner: FakeRunner(), files: RootedFiles(roots: []))
    }

    @Test func aNoteNamesTheLauncherByItsFullPath() {
        let command = CLICommand(on: machine(["XCREW_ROOT": "/plugins/cache/market/xcrew/1.0.0"]))
        #expect(command("why") == "/plugins/cache/market/xcrew/1.0.0/libexec/xcrew why")
    }

    @Test func aPluginHookNamesItsOwnRootFirst() {
        let command = CLICommand(on: machine(["CLAUDE_PLUGIN_ROOT": "/plugins/cache/market/xcrew/2.0.0", "XCREW_ROOT": "/elsewhere"]))
        #expect(command("doctor") == "/plugins/cache/market/xcrew/2.0.0/libexec/xcrew doctor")
    }

    @Test func aPathWithASpaceStaysOneWord() {
        let command = CLICommand(on: machine(["XCREW_ROOT": "/Volumes/Shared Drive/xcrew"]))
        #expect(command("plans") == "'/Volumes/Shared Drive/xcrew/libexec/xcrew' plans")
    }
}
