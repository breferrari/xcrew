import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// The build of the Xcode a run used, for the mod to start a scope's usual time afresh when it changes: MobileBuildMCP's
/// from its log, the Xcode MCP's from the one Xcode open when its result comes.
@Suite struct RunXcodeTests {
    /// The test bed's `raw/retry.log` head (MobileBuildMCP 2.7.1), as captured: xcodebuild names itself by its full path
    /// even when the server runs it through `xcrun`.
    static let logHead = """
        Command line invocation:
            /Applications/Xcode-27.2.0.app/Contents/Developer/usr/bin/xcodebuild -workspace /testbed/field/Field.xcworkspace -scheme Feature -skipMacroValidation -destination "platform=iOS Simulator,id=00000000-0000-0000-0000-000000000001" -collect-test-diagnostics never COMPILER_INDEX_STORE_ENABLE=NO ONLY_ACTIVE_ARCH=YES -packageCachePath /testbed/user/Library/Caches/org.swift.swiftpm -derivedDataPath /testbed/DerivedData -parallel-testing-enabled NO -retry-tests-on-failure -test-iterations 3 "-only-testing:FeatureTests/ProbeTests" -testProductsPath /testbed/user/Library/Developer/MobileBuildMCP/workspaces/field-54b29e51cd09/test-products/test_sim_2026-10-31T05-25-35-446Z_pid7447_f05ff1fc.xctestproducts build-for-testing

        Build settings from command line:

        """

    /// A MobileBuildMCP build's report, its log holding `log`, on a Mac whose applications hold `apps`.
    func mobileReport(log: String, apps: [(name: String, build: String)]) async -> Report {
        let project = Project.temporary()
        let home = project.root.appending(path: "home")
        let applications = project.root.appending(path: "Applications")
        for app in apps { FakeXcode.install(in: applications, app.name, version: "27.2", build: app.build) }
        project.write(log, to: "home/logs/build.log")
        let text = "\n🔨 Build\n\n✅ Build succeeded. (⏱️ 3.4s)\n  └ Files:\n     └── ~/logs/build.log — Build Logs\n"
        let machine = Machine(environment: [:], home: home, runner: FakeRunner(), applications: applications, files: RootedFiles(roots: [home, applications]))
        return await Report.make(kind: .build, output: ToolOutput(text: text, server: .mobileBuildMCP), home: home.path, runner: FakeRunner(), project: project, machine: machine)
    }

    /// An Xcode MCP build's report on a Mac whose open Xcodes are `open`, of those installed in `apps`.
    func xcodeReport(open: [String], apps: [(name: String, build: String)]) async -> Report {
        let project = Project.temporary()
        let home = project.root.appending(path: "home")
        let applications = project.root.appending(path: "Applications")
        for app in apps { FakeXcode.install(in: applications, app.name, version: "27.2", build: app.build) }
        let programs = Dictionary(uniqueKeysWithValues: open.enumerated().map { (Int32(200 + $0.offset), "\(applications.path)/\($0.element)/Contents/MacOS/Xcode") })
        let runner = FakeRunner(responses: FakeSession.responses(serving: nil, programs: programs))
        let machine = Machine(environment: [:], home: home, runner: runner, applications: applications, files: RootedFiles(roots: [home, applications]))
        return await Report.make(kind: .build, output: Captured.output("xcodeBuildPassed"), home: home.path, runner: runner, project: project, machine: machine)
    }

    @Test func aMobileBuildMCPRunNamesTheBuildOfTheXcodeItsLogNames() async {
        let report = await mobileReport(log: Self.logHead, apps: [("Xcode-27.2.0.app", "27C52"), ("Xcode-26.4.app", "17E192")])
        #expect(report.xcodeBuild == "27C52")
    }

    /// A path with a space is quoted whole.
    @Test func anXcodeWhoseNameHasASpaceIsReadWhole() {
        let line = #"    "/Applications/Xcode 27.app/Contents/Developer/usr/bin/xcodebuild" -scheme Feature build"#
        #expect(RunXcode.app(in: Substring(line))?.path == "/Applications/Xcode 27.app")
    }

    /// The invocation is the log's head, which ends at its first blank line: a path further down isn't the one that ran.
    @Test func aPathBelowTheHeadIsNotRead() async {
        let log = "Command line invocation:\n    xcodebuild -scheme Feature build\n\nSwiftCompile normal arm64 /p/Kit.swift\n    /Applications/Xcode-27.2.0.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc\n"
        #expect(await mobileReport(log: log, apps: [("Xcode-27.2.0.app", "27C52")]).xcodeBuild == nil)
    }

    @Test func aLogNamingNoXcodeNamesNoBuild() async {
        #expect(await mobileReport(log: "Build settings from command line:\n", apps: [("Xcode-27.2.0.app", "27C52")]).xcodeBuild == nil)
    }

    /// An Xcode with no `version.plist` gives no build to tell its updates apart.
    @Test func anXcodeWithNoBuildNamesNone() async {
        let project = Project.temporary()
        let applications = project.root.appending(path: "Applications")
        FakeXcode.install(in: applications, "Xcode-27.2.0.app", version: "27.2", build: nil)
        #expect(RunXcode.build(ofApp: applications.appending(path: "Xcode-27.2.0.app"), files: LocalFiles()) == nil)
    }

    @Test func anXcodeMCPRunNamesTheBuildOfTheOneXcodeOpen() async {
        let report = await xcodeReport(open: ["Xcode-26.4.app"], apps: [("Xcode-27.2.0.app", "27C52"), ("Xcode-26.4.app", "17E192")])
        #expect(report.xcodeBuild == "17E192")
    }

    /// With two Xcodes open, either may have built.
    @Test func anXcodeMCPRunWithTwoOpenNamesNone() async {
        let report = await xcodeReport(open: ["Xcode-26.4.app", "Xcode-27.2.0.app"], apps: [("Xcode-27.2.0.app", "27C52"), ("Xcode-26.4.app", "17E192")])
        #expect(report.xcodeBuild == nil)
    }

    @Test func theBuildIsInTheReportsJSON() throws {
        var report = Report(ok: true, failures: [], notes: [], reading: .result)
        report.xcodeBuild = "27C52"
        let json = try #require(String(data: try JSONEncoder().encode(report), encoding: .utf8))
        #expect(json.contains(#""xcodeBuild":"27C52""#), "\(json)")
        #expect(try JSONDecoder().decode(Report.self, from: Data(json.utf8)).xcodeBuild == "27C52")
    }
}
