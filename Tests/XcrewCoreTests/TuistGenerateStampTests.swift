import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// Every `tuist generate` writes the workspace's settings anew, even when the manifests didn't change, so its time says a
/// generate ran (docs/findings.md, *When a generated project is stale*). A Tuist that stops doing so shows red here, on a
/// Mac that has Tuist; CI has none and skips.
@Suite(.enabled(if: SystemCommandRunner().which("tuist") != nil, "Tuist isn't installed"))
struct TuistGenerateStampTests {
    @Test func aGenerateThatChangesNothingStillMovesTheStamp() async throws {
        let project = Project.temporary()
        defer { try? FileManager.default.removeItem(at: project.root) }
        project.write("import ProjectDescription\nlet tuist = Tuist()\n", to: "Tuist.swift")
        project.write(
            "import ProjectDescription\nlet project = Project(name: \"App\", targets: [.target(name: \"App\", destinations: .iOS, product: .app, bundleId: \"dev.example.app\", sources: [\"Sources/**\"])])\n",
            to: "Project.swift"
        )
        project.write("import SwiftUI\n@main struct App: SwiftUI.App { var body: some Scene { WindowGroup { Text(\"App\") } } }\n", to: "Sources/App.swift")
        let generate = { await SystemCommandRunner().run(["/bin/sh", "-c", "cd '\(project.root.path)' && tuist generate --no-open"], stdin: nil) }
        let first = await generate()
        #expect(first.status == 0, "\(first.stdout)\(first.stderr)")
        let stamp = try #require(GenerateStamp.of(app: "", in: project))
        #expect(stamp != "")
        try await Task.sleep(for: .milliseconds(20))
        let second = await generate()
        #expect(second.status == 0, "\(second.stdout)\(second.stderr)")
        #expect(GenerateStamp.of(app: "", in: project) != stamp)
    }
}
