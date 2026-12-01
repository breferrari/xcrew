import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// What tells that a Tuist app was generated since a manifest edit, whoever ran the generate: its workspace's
/// `WorkspaceSettings.xcsettings`, which every `tuist generate` writes anew (docs/findings.md, *When a generated project is stale*).
@Suite struct GenerateStampTests {
    /// A project whose Tuist app sits in `app`.
    static func tuist(app: String = "ios") -> Project {
        let project = Project.temporary()
        project.write("import ProjectDescription\n", to: app.isEmpty ? "Tuist.swift" : "\(app)/Tuist.swift")
        return project
    }

    @Test func aTuistAppsStampIsItsWorkspaceSettingsTime() {
        let project = Self.tuist()
        project.writeWorkspaceSettings(in: "ios/App.xcworkspace", at: 1_577_836_800.5)
        #expect(GenerateStamp.of(app: "ios", in: project) == "1577836800.5")
    }

    @Test func theNewestOfAnAppsWorkspacesIsItsStamp() {
        let project = Self.tuist()
        project.writeWorkspaceSettings(in: "ios/App.xcworkspace", at: 1_577_836_800)
        project.writeWorkspaceSettings(in: "ios/Other.xcworkspace", at: 1_577_836_900)
        #expect(GenerateStamp.of(app: "ios", in: project) == "1577836900.0")
    }

    /// Never generated, it has no stamp yet, which a first generate then gives it: empty, not none.
    @Test func aTuistAppWithoutAWorkspaceHasAnEmptyStamp() {
        #expect(GenerateStamp.of(app: "ios", in: Self.tuist()) == "")
    }

    /// The root's app is named by an empty path, as the mod's marks name it, or by `.` on the command line.
    @Test func theRootsAppIsNamedByAnEmptyPathOrADot() {
        let project = Self.tuist(app: "")
        project.writeWorkspaceSettings(in: "App.xcworkspace", at: 1_577_836_800)
        #expect(GenerateStamp.of(app: "", in: project) == "1577836800.0")
        #expect(GenerateStamp.of(app: ".", in: project) == "1577836800.0")
    }

    /// Nothing records what an XcodeGen generate writes each time, so its apps have none.
    @Test func anXcodeGenAppHasNoStamp() {
        let project = Project.temporary()
        project.write("name: App\n", to: "ios/project.yml")
        project.writeWorkspaceSettings(in: "ios/App.xcworkspace", at: 1_577_836_800)
        #expect(GenerateStamp.of(app: "ios", in: project) == nil)
    }
}
