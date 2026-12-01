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

    /// Writes a workspace's settings file, last modified at `seconds` since 1970.
    static func settings(in project: Project, workspace: String, at seconds: TimeInterval) {
        let path = "\(workspace)/xcshareddata/WorkspaceSettings.xcsettings"
        project.write("<plist/>\n", to: path)
        try! FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: project.root.appending(path: path).path)
    }

    @Test func aTuistAppsStampIsItsWorkspaceSettingsTime() {
        let project = Self.tuist()
        Self.settings(in: project, workspace: "ios/App.xcworkspace", at: 1_577_836_800.5)
        #expect(GenerateStamp.of(app: "ios", in: project) == "1577836800.5")
    }

    @Test func theNewestOfAnAppsWorkspacesIsItsStamp() {
        let project = Self.tuist()
        Self.settings(in: project, workspace: "ios/App.xcworkspace", at: 1_577_836_800)
        Self.settings(in: project, workspace: "ios/Other.xcworkspace", at: 1_577_836_900)
        #expect(GenerateStamp.of(app: "ios", in: project) == "1577836900.0")
    }

    /// Never generated, it has no stamp yet, which a first generate then gives it: empty, not none.
    @Test func aTuistAppWithoutAWorkspaceHasAnEmptyStamp() {
        #expect(GenerateStamp.of(app: "ios", in: Self.tuist()) == "")
    }

    /// The root's app is named by an empty path, as the mod's marks name it, or by `.` on the command line.
    @Test func theRootsAppIsNamedByAnEmptyPathOrADot() {
        let project = Self.tuist(app: "")
        Self.settings(in: project, workspace: "App.xcworkspace", at: 1_577_836_800)
        #expect(GenerateStamp.of(app: "", in: project) == "1577836800.0")
        #expect(GenerateStamp.of(app: ".", in: project) == "1577836800.0")
    }

    /// Nothing records what an XcodeGen generate writes each time, so its apps have none.
    @Test func anXcodeGenAppHasNoStamp() {
        let project = Project.temporary()
        project.write("name: App\n", to: "ios/project.yml")
        Self.settings(in: project, workspace: "ios/App.xcworkspace", at: 1_577_836_800)
        #expect(GenerateStamp.of(app: "ios", in: project) == nil)
    }
}
