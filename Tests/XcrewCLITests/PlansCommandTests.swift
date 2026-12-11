import Foundation
import Testing
@testable import XcrewCLI
@testable import XcrewCore
import XcrewTestSupport

/// `xcrew plans`: every test plan the project's schemes name that runs each test under several configurations, each with
/// the schemes that run it by default and those that only name it, as the briefing and the note on a run of no tests
/// point to.
@Suite struct PlansCommandTests {
    /// Every plan and every scheme, however many: 60 schemes share one plan here.
    @Test func everyPlanAndEverySchemeIsListed() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        let schemes = (1...60).map { "S" + String(repeating: "0", count: 3 - String($0).count) + String($0) }
        for scheme in schemes { project.writeScheme(scheme, plan: "Shared.xctestplan") }
        project.write(#"{"configurations":[{"name":"Light"},{"name":"Dark"}],"testTargets":[],"version":1}"#, to: "Shared.xctestplan")
        project.writeScheme("Other", plan: "Other.xctestplan")
        project.write(#"{"configurations":[{"name":"One"},{"name":"Two"}],"testTargets":[],"version":1}"#, to: "Other.xctestplan")
        let run = await Run("plans", context: .fake(FakeRunner(), project: project))
        #expect(run.status == 0)
        #expect(schemes.allSatisfy { run.text.contains("`\($0)`") } && !run.text.contains("more"), "\(run.text)")
        #expect(run.text.contains("Test plan `Other`, the default of scheme `Other`, runs each test under each of its configurations: One and Two."), "\(run.text)")
    }

    /// A scheme's second plan, not its default, of three configurations, as a UI scheme of a large app had in the field:
    /// listed, with the scheme that names it and that it isn't its default.
    @Test func aSchemesSecondPlanIsListed() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        Self.writeScheme("AppUI", plans: [("Smoke.xctestplan", true), ("Devices.xctestplan", false)], in: project)
        project.write(#"{"configurations":[{"name":"Only"}],"testTargets":[],"version":1}"#, to: "Smoke.xctestplan")
        project.write(#"{"configurations":[{"name":"Small"},{"name":"Medium"},{"name":"Large"}],"testTargets":[],"version":1}"#, to: "Devices.xctestplan")
        let run = await Run("plans", context: .fake(FakeRunner(), project: project))
        #expect(run.text == "Test plan `Devices`, which scheme `AppUI` names but doesn't run by default, runs each test under each of its configurations: Small, Medium and Large.", "\(run.text)")
    }

    /// A plan one scheme runs by default and another names besides its own says both.
    @Test func aPlanSaysWhichSchemesRunItByDefaultAndWhichNameIt() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        project.writeScheme("App", plan: "Full.xctestplan")
        Self.writeScheme("AppUI", plans: [("Smoke.xctestplan", true), ("Full.xctestplan", false)], in: project)
        project.write(#"{"configurations":[{"name":"Only"}],"testTargets":[],"version":1}"#, to: "Smoke.xctestplan")
        project.write(#"{"configurations":[{"name":"Light"},{"name":"Dark"}],"testTargets":[],"version":1}"#, to: "Full.xctestplan")
        let run = await Run("plans", context: .fake(FakeRunner(), project: project))
        #expect(run.text == "Test plan `Full`, the default of scheme `App` and named by scheme `AppUI`, runs each test under each of its configurations: Light and Dark.", "\(run.text)")
    }

    /// A shared scheme that names these plans, each `default` or not.
    static func writeScheme(_ name: String, plans: [(file: String, isDefault: Bool)], in project: Project) {
        let references = plans.map { #"<TestPlanReference reference = "container:\#($0.file)"\#($0.isDefault ? #" default = "YES""# : "")></TestPlanReference>"# }
        project.write(#"<?xml version="1.0" encoding="UTF-8"?><Scheme><TestAction><TestPlans>"# + references.joined() + "</TestPlans></TestAction></Scheme>", to: "App.xcodeproj/xcshareddata/xcschemes/\(name).xcscheme")
    }

    /// A project none of whose plans runs each test under several configurations says so.
    @Test func noPlanOfSeveralConfigurationsIsSaidSo() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        let run = await Run("plans", context: .fake(FakeRunner(), project: project))
        #expect(run.text == "xcrew: no test plan here runs each test under several configurations", "\(run.text)")
    }
}
