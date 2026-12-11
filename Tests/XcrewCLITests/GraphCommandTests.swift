import Foundation
import Testing
@testable import XcrewCLI
import XcrewCore
import XcrewTestSupport

/// `xcrew graph` in words and as JSON, and `--owner` for one file.
@Suite struct GraphCommandTests {
    /// `App` on `Feature` on `Core`, in Xcode 27.2's JSON format; App's source imports Core, which it reaches only
    /// through Feature.
    func project() -> Project {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        project.write("""
            {
              "files": [
                { "kind": "folder", "path": "Core", "target-membership": [ "Core" ] },
                { "kind": "folder", "path": "Feature", "target-membership": [ "Feature" ] },
                { "kind": "folder", "path": "App", "target-membership": [ "App" ] },
              ],
              "targets": [
                { "name": "Core", "id": "C", "product-type": "framework", "product": "Products/Core.framework" },
                { "name": "Feature", "id": "F", "product-type": "framework", "product": "Products/Feature.framework", "dependencies": [ "Core" ] },
                { "name": "App", "id": "A", "product-type": "application", "product": "Products/App.app", "dependencies": [ "Feature" ] },
                { "name": "AppTests", "id": "AT", "product-type": "bundle.unit-test", "product": "Products/AppTests.xctest", "test-host-target": "App" },
              ],
            }
            """, to: "App.xcodeproj/project.xcproj")
        project.write("import Core\n", to: "Feature/Screen.swift")
        project.write("import SwiftUI\nimport Feature\nimport Core\n", to: "App/App.swift")
        return project
    }

    @Test func wordsNameEachModuleAndEachImportThatIsntADirectDependency() async {
        let run = await Run("graph", context: .fake(project: project()))
        #expect(run.status == 0)
        #expect(run.output == [
            "3 modules, as the projects declare them.",
            "Imports of them in this project's own sources: 2 declared, 1 transitive-only.",
            "  transitive-only: App imports Core at App/App.swift:3",
        ])
    }

    /// The field's shape: a Tuist app whose workspace also holds the packages it installed, their sources under
    /// `Tuist/.build/checkouts`, where one package module imports another it doesn't declare. On a large app that was
    /// 1,696 undeclared imports, all in those checkouts, and none in the app's own code. A package target that depends on
    /// one it doesn't import isn't the project's to fix either.
    func fieldProject() -> Project {
        let project = project()
        project.write(#"<?xml version="1.0" encoding="UTF-8"?><Workspace version="1.0"><FileRef location="group:App.xcodeproj"/><FileRef location="group:Tuist/.build/checkouts/kit/Kit.xcodeproj"/></Workspace>"#, to: "App.xcworkspace/contents.xcworkspacedata")
        project.write("""
            {
              "files": [
                { "kind": "folder", "path": "Sources/KitCore", "target-membership": [ "KitCore" ] },
                { "kind": "folder", "path": "Sources/KitUI", "target-membership": [ "KitUI" ] },
              ],
              "targets": [
                { "name": "KitCore", "id": "K", "product-type": "framework", "product": "Products/KitCore.framework" },
                { "name": "KitUI", "id": "U", "product-type": "framework", "product": "Products/KitUI.framework" },
                { "name": "KitExtras", "id": "E", "product-type": "framework", "product": "Products/KitExtras.framework", "dependencies": [ "KitCore" ] },
              ],
            }
            """, to: "Tuist/.build/checkouts/kit/Kit.xcodeproj/project.xcproj")
        project.write("import KitCore\n", to: "Tuist/.build/checkouts/kit/Sources/KitUI/View.swift")
        return project
    }

    /// Words are a summary: modules counted, imports audited in this project's own sources only, and the rest counted.
    @Test func wordsAuditOnlyThisProjectsOwnSources() async {
        let run = await Run("graph", context: .fake(project: fieldProject()))
        #expect(run.status == 0)
        #expect(run.output == [
            "6 modules, 3 of them in other projects' code, as the projects declare them.",
            "Imports of them in this project's own sources: 2 declared, 1 transitive-only.",
            "  transitive-only: App imports Core at App/App.swift:3",
            "Not audited: 1 import in other projects' code.",
        ])
    }

    /// JSON keeps everything, with what's other projects' code marked.
    @Test func jsonMarksOtherProjectsCode() async throws {
        let run = await Run("graph", "--json", context: .fake(project: fieldProject()))
        let graph = try JSONDecoder().decode(ModuleGraph.self, from: Data(run.text.utf8))
        #expect(graph.modules.filter { $0.external == true }.map(\.name) == ["KitCore", "KitExtras", "KitUI"])
        #expect(graph.unimported.filter { $0.external == true }.map { "\($0.target) on \($0.dependency)" } == ["KitExtras on KitCore"])
        #expect(graph.imports.filter { $0.external == true }.map { "\($0.target) \($0.module) \($0.placement.rawValue)" } == ["KitUI KitCore undeclared"])
        #expect(graph.imports.filter { $0.external != true }.count == 3)
    }

    @Test func jsonCarriesTheWholeGraph() async throws {
        let run = await Run("graph", "--json", context: .fake(project: project()))
        let graph = try JSONDecoder().decode(ModuleGraph.self, from: Data(run.text.utf8))
        #expect(graph.modules.map(\.name) == ["App", "Core", "Feature"])
        #expect(graph.imports.map(\.placement) == [.declared, .transitiveOnly, .declared])
        #expect(graph.otherImports == ["SwiftUI": 1])
    }

    @Test func ownerNamesTheTargetsThatBuildAFile() async {
        let project = project()
        #expect(await Run("graph", "--owner", "App/App.swift", context: .fake(project: project)).output == ["App/App.swift: App"])
        #expect(await Run("graph", "--owner", project.root.appending(path: "Core/Store.swift").path, context: .fake(project: project)).output == ["Core/Store.swift: Core"])
        let none = await Run("graph", "--owner", "Notes.md", context: .fake(project: project))
        #expect(none.output == ["Notes.md: no target builds it"])
        #expect(none.status == 0)
    }

    @Test func aWorkspaceItCantReadSaysWhyAndFails() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        project.write("not a project", to: "App.xcodeproj/project.xcproj")
        let run = await Run("graph", context: .fake(project: project))
        #expect(run.status == 1)
        #expect(run.output.first?.hasPrefix("The workspace couldn't be read: App.xcodeproj couldn't be read") == true)
    }
}
