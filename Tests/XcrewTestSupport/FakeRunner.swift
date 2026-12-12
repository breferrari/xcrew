import Foundation
import XcrewCore

/// Answers commands from a table keyed by the joined argv; anything else reads as not found.
public struct FakeRunner: CommandRunning {
    public var installed: Set<String> = []
    public var responses: [String: CommandResult] = [:]
    /// Where `which` finds a program, for one that must be a real file; others sit in a folder that doesn't exist.
    public var paths: [String: String] = [:]

    public init(installed: Set<String> = [], responses: [String: CommandResult] = [:]) {
        self.installed = installed
        self.responses = responses
    }

    public func run(_ argv: [String], stdin: Data?) async -> CommandResult {
        responses[argv.joined(separator: " ")] ?? .notFound
    }

    public func which(_ name: String) -> String? {
        paths[name] ?? (installed.contains(name) ? "/nonexistent/bin/\(name)" : nil)
    }

    /// `simctl list devices --json` on one iOS runtime, each device by name, udid, state and whether `simctl` can run it.
    public static func simctlDevices(_ devices: [(name: String, udid: String, state: String, isAvailable: Bool)]) -> CommandResult {
        let entries = devices.map { #"{"name":"\#($0.name)","udid":"\#($0.udid)","state":"\#($0.state)","isAvailable":\#($0.isAvailable),"deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-17"}"# }
        return CommandResult(status: 0, stdout: #"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-2":[\#(entries.joined(separator: ","))]}}"#)
    }

    /// A Mac whose available simulators are these, on one iOS runtime, as `simctl list devices available` lists them.
    public static func simulators(_ names: [String]) -> FakeRunner {
        let devices = names.enumerated().map { #"{"name":"\#($1)","udid":"\#($0)","isAvailable":true}"# }.joined(separator: ",")
        return FakeRunner(responses: ["xcrun simctl list devices available --json": .init(status: 0, stdout: #"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-2":[\#(devices)]}}"#)])
    }
}

extension CheckContext {
    /// Apps live in the project's `Applications` folder unless `applications` names another, never the Mac's own.
    /// Its files are read below the project, its applications and the other folders the test made it `reading`; `files`,
    /// as `LocalFiles()` for a test about the real disk, replaces all of them.
    public static func fake(_ runner: FakeRunner = FakeRunner(), project: Project = .temporary(), environment: [String: String] = [:], processID: Int32 = 1, applications: URL? = nil, now: Date? = nil, reading: [URL] = [], files: (any FileReading)? = nil) -> CheckContext {
        fake(running: runner, project: project, environment: environment, processID: processID, applications: applications, now: now, reading: reading, files: files)
    }

    /// The same, with every command it starts kept by `runner`, for a test that counts them.
    public static func fake(recording runner: RecordingRunner, project: Project = .temporary(), environment: [String: String] = [:], processID: Int32 = 1, applications: URL? = nil, now: Date? = nil, reading: [URL] = [], files: (any FileReading)? = nil) -> CheckContext {
        fake(running: runner, project: project, environment: environment, processID: processID, applications: applications, now: now, reading: reading, files: files)
    }

    public static func fake(running runner: any CommandRunning, project: Project = .temporary(), environment: [String: String] = [:], processID: Int32 = 1, applications: URL? = nil, now: Date? = nil, reading: [URL] = [], files: (any FileReading)? = nil) -> CheckContext {
        let apps = applications ?? project.root.appending(path: "Applications")
        return CheckContext(project: project, machine: Machine(environment: environment, home: project.root.appending(path: "home"), runner: runner, processID: processID, applications: apps, now: { now ?? Date() }, files: files ?? RootedFiles(roots: [project.root, apps] + reading)))
    }
}
