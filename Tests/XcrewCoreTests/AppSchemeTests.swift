import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// The scheme that launches the app, as Claude reads it beside the Xcode MCP's runs: the config's `app` profile's, and
/// none without one.
@Suite struct AppSchemeTests {
    /// A project whose config's `app` profile names `appProfile`, beside a `unit` profile; no `app` profile with nil.
    static func project(appProfile: String? = "App") -> Project {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        project.write(ConfigRenderer.render(.init(container: "App.xcodeproj", testSimulator: "iPhone 17", appScheme: appProfile, testScheme: "Core"), root: project.root), to: ".mobilebuildmcp/config.yaml")
        return project
    }

    @Test func theAppProfilesSchemeIsNamed() {
        let shell = Self.project(appProfile: "Shell")
        #expect(AppScheme.of(shell, layout: shell.layout(.anywhereButHome))?.name == "Shell")
    }

    /// The project's own schemes aren't read: only the `app` profile names one.
    @Test func withoutAnAppProfileNoSchemeIsNamed() {
        let project = Self.project(appProfile: nil)
        project.writePBXProj(["App": "application"])
        project.writeScheme("App", building: ["App"], launching: "App")
        #expect(AppScheme.of(project, layout: project.layout(.anywhereButHome)) == nil)
        try? FileManager.default.removeItem(at: project.mobileBuildMCPConfig)
        #expect(AppScheme.of(project, layout: project.layout(.anywhereButHome)) == nil)
    }

    @Test func theNotesSayWhatRunProjectRunsAndOfferTheSwitch() {
        let scheme = AppScheme(name: "App", resetsOnRegenerate: false)
        #expect(scheme.briefingNote == "The Xcode MCP's `RunProject` builds and runs Xcode's active scheme and takes no scheme of its own; `XcodeSwitchScheme` selects one in the person's open Xcode and keeps the run destination. `App` launches the app.")
        #expect(scheme.failedLaunchNote == "xcrew: `RunProject` built Xcode's active scheme and launched nothing from it, which happens when that scheme has no app to launch, and also when the app fails at launch. `App` launches the app. `XcodeSwitchScheme` selects a scheme in the person's open Xcode and keeps the run destination.")
    }

    /// The reset is recorded for a Tuist regenerate alone (docs/findings.md), so an XcodeGen project isn't told of one.
    @Test func onlyATuistProjectIsToldARegenerateResetsTheSelection() {
        let tuist = Self.project(), xcodeGen = Self.project(), plain = Self.project()
        tuist.write("import ProjectDescription\n", to: "Tuist.swift")
        xcodeGen.write("name: App\n", to: "project.yml")
        #expect(AppScheme.of(tuist, layout: tuist.layout(.anywhereButHome))?.resetsOnRegenerate == true)
        #expect(AppScheme.of(xcodeGen, layout: xcodeGen.layout(.anywhereButHome))?.resetsOnRegenerate == false)
        #expect(AppScheme.of(plain, layout: plain.layout(.anywhereButHome))?.resetsOnRegenerate == false)
    }

    @Test func aGeneratedProjectsNotesSayARegenerateResetsTheSelection() {
        let reset = " A regenerate resets Xcode's selection to the first scheme in alphabetical order."
        #expect(AppScheme(name: "App", resetsOnRegenerate: true).briefingNote.hasSuffix(reset))
        #expect(AppScheme(name: "App", resetsOnRegenerate: true).failedLaunchNote.hasSuffix(reset))
    }
}
