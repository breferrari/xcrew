import Foundation
import Testing

extension ShimTests {
    /// The programs the shim may start, each put ahead of the real one by a stand-in that writes its name to
    /// `PROCESS_LOG` when that's set. The shell's own builtins and subshells start no program and aren't counted.
    static let counted = ["cat", "cp", "cut", "date", "dirname", "find", "grep", "lockf", "mkdir", "mount", "mv", "ps", "rm", "sed", "sort", "stat", "touch", "tr", "xargs"]

    /// Puts the stand-ins in place; the fake `swift` and `shasum` count themselves already.
    func countingPrograms() throws {
        for name in Self.counted {
            let real = ["/bin/\(name)", "/usr/bin/\(name)", "/sbin/\(name)"].first { FileManager.default.isExecutableFile(atPath: $0) }
            try write("#!/bin/sh\n[ -n \"${PROCESS_LOG:-}\" ] && echo \(name) >> \"$PROCESS_LOG\"\nexec \(try #require(real)) \"$@\"\n", to: "fakebin/\(name)", executable: true)
        }
    }

    /// The programs one run of the shim started, sorted. Only the stand-ins are on its `PATH`, so a program not in
    /// `counted` isn't found and the run says so, rather than starting uncounted.
    func started(_ arguments: String..., input: String? = nil) async throws -> [String] {
        let log = root.deletingLastPathComponent().appending(path: "processes-\(UUID().uuidString).log")
        let process = try await shim(arguments, environment: ["PROCESS_LOG": log.path, "PATH": root.appending(path: "fakebin").path], input: input)
        #expect(process.status == 0, "\(process.errors)")
        #expect(!process.errors.contains("not found"), "\(process.errors)")
        let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init).sorted()
    }

    // What the shim starts once its build is there, counted. Each list is the count. A change to one is a change to what
    // xcrew costs, a decision for review, not a test to bring up to date. The first run's build isn't counted here: its
    // stamp clean-up goes on in the background after the run ends.

    /// Every call the mod and the hooks make that runs the CLI: one `find` that the sources are older than the stamp.
    @Test func aCallWithTheBuildThereStartsOneFind() async throws {
        try countingPrograms()
        _ = try await shim("help")
        #expect(try await started("help") == ["find"])
        #expect(builds == 1 && hashes == 1)
    }

    /// The mod asks for the build's path at each session start and after each of your prompts.
    @Test func askingForTheBuildsPathStartsOneFind() async throws {
        try countingPrograms()
        _ = try await shim("help")
        #expect(try await started("--binary-path") == ["find"])
    }

    /// The SessionEnd hook reads the session's id from the event and removes what the session left: here, nothing.
    @Test func aSessionsEndStartsSixPrograms() async throws {
        try countingPrograms()
        _ = try await shim("help")
        #expect(try await started("hook", "session-end", input: Self.event("SessionEnd")) == ["cat", "mv", "rm", "sed", "tr", "tr"])
    }

    /// With a session's stamp left, the hook moves it aside and removes it: one more `rm`.
    @Test func aSessionsEndWithItsStampLeftStartsSevenPrograms() async throws {
        try countingPrograms()
        _ = try await shim("help")
        try FileManager.default.createDirectory(at: stamp, withIntermediateDirectories: true)
        #expect(try await started("hook", "session-end", input: Self.event("SessionEnd")) == ["cat", "mv", "rm", "rm", "sed", "tr", "tr"])
        #expect(!FileManager.default.fileExists(atPath: stamp.path))
    }
}
