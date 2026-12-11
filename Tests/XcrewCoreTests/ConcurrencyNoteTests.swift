import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// The note after a MobileBuildMCP build whose log holds any concurrency diagnostic: their counts, as facts.
@Suite struct ConcurrencyNoteTests {
    /// A build result listing `listed` warnings, whose log under the home holds `diagnostics` concurrency ones: 8 in
    /// `Kit`, the rest in `Feature`, by their task headers.
    func report(listed: Int, diagnostics: Int, json: Bool = false, heading: Int? = nil, environment: [String: String] = [:]) async -> Report {
        let project = Project.temporary()
        let home = project.root.appending(path: "home")
        var log = "SwiftCompile normal arm64 /p/Kit/Kit.swift (in target 'Kit' from project 'App')\n"
        for line in 1..<(diagnostics + 1) {
            if line == 9 { log += "SwiftCompile normal arm64 /p/Feature/Feature.swift (in target 'Feature' from project 'App')\n" }
            let file = line <= 8 ? "/p/Kit/Kit.swift" : "/p/Feature/Feature.swift"
            let group = line % 3 == 0 ? "RegionIsolation::SendingRisksDataRace" : "MutableGlobalVariable"
            log += "\(file):\(line):1: warning: diagnostic \(line) [#\(group)]\n"
        }
        project.write(log, to: "home/logs/build.log")
        let warnings = (1..<(listed + 1)).map { "  ⚠ diagnostic \($0)\n    /p/Kit/Kit.swift:\($0)\n" }.joined(separator: "\n")
        let listedJSON = (1..<(listed + 1)).map { #"{"message":"diagnostic \#($0)","location":"/p/Kit/Kit.swift:\#($0)"}"# }.joined(separator: ",")
        // MobileBuildMCP writes the warnings section only when it has warnings.
        let section = listed == 0 && heading == nil ? "" : "Warnings (\(heading ?? listed)):\n\n\(warnings)\n"
        // A passing run may answer in JSON, which names its log among its artifacts.
        let text = json
            ? #"{"schema":"mobilebuildmcp.output.build-result","schemaVersion":"3","didError":false,"error":null,"data":{"summary":{"status":"SUCCEEDED","durationMs":3400},"artifacts":{"buildLogPath":"~/logs/build.log"},"diagnostics":{"warnings":[\#(listedJSON)],"errors":[]}}}"#
            : "\n🔨 Build\n\n\(section)✅ Build succeeded. (⏱️ 3.4s)\n  └ Files:\n     └── ~/logs/build.log — Build Logs\n"
        let machine = Machine(environment: environment, home: home, runner: FakeRunner(), applications: project.root.appending(path: "Applications"), files: RootedFiles(roots: [home, project.root.appending(path: "Applications")]))
        return await Report.make(kind: .build, output: ToolOutput(text: text, server: .mobileBuildMCP), home: home.path, runner: FakeRunner(), project: project, machine: machine)
    }

    /// Claude's Bash tool has no plugin folder on its `PATH`, so the note names the CLI by its full path.
    @Test func theNoteNamesTheCLIByItsFullPath() async {
        let summary = await report(listed: 12, diagnostics: 12, environment: ["XCREW_ROOT": "/plugins/xcrew"]).concurrency
        #expect(summary?.note.hasSuffix("`/plugins/xcrew/libexec/xcrew concurrency` lists each by compiler group and module.") == true, "\(summary?.note ?? "")")
    }

    @Test func aBuildWithManyGivesTheirCountsAsFacts() async {
        let summary = await report(listed: 12, diagnostics: 12).concurrency
        #expect(summary?.count == 12)
        #expect(summary?.note == "xcrew: this build's log has 12 Swift concurrency diagnostics in 2 modules; `xcrew concurrency` lists each by compiler group and module.")
    }

    @Test func aPassingRunsJSONNamesItsLog() async {
        #expect(await report(listed: 12, diagnostics: 12, json: true).concurrency?.count == 12)
    }

    /// A log with one concurrency diagnostic gives the note, in the singular.
    @Test func aBuildWithOneGivesItsCount() async {
        let summary = await report(listed: 12, diagnostics: 1).concurrency
        #expect(summary?.note == "xcrew: this build's log has 1 Swift concurrency diagnostic in 1 module; `xcrew concurrency` lists each by compiler group and module.", "\(summary?.note ?? "")")
    }

    /// A log with no concurrency diagnostic among its warnings has no note.
    @Test func aBuildWithNoneHasNone() async {
        #expect(await report(listed: 12, diagnostics: 0).concurrency == nil)
    }

    /// A result cut inside its list, as a background task's notification, counts the warnings its heading gives.
    @Test func aResultCutInsideItsListCountsItsHeading() async {
        #expect(await report(listed: 3, diagnostics: 12, heading: 12).concurrency?.count == 12)
    }

    /// The result lists every warning once: one listing none can't have a concurrency one, so its log isn't read.
    @Test func aResultListingNoneLeavesTheLogUnread() async {
        #expect(await report(listed: 0, diagnostics: 12).concurrency == nil)
    }
}
