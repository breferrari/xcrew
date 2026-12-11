import Foundation
import Testing
import XcrewCore
import XcrewTestSupport

/// The MobileBuildMCP launcher with a project that pins its Xcode: it asks the xcrew CLI for the pinned developer folder,
/// waiting for its answer however long it takes and never building it, and records what it did for the doctor.
@Suite struct LauncherTests {
    let base = FileManager.default.temporaryDirectory.appending(path: "xcrew-launcher-\(UUID().uuidString)")
    let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    var plugin: URL { base.appending(path: "plugin") }
    var project: URL { base.appending(path: "project") }
    var cache: URL { base.appending(path: "cache") }

    init() throws {
        try FileManager.default.createDirectory(at: plugin.appending(path: "libexec"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: repository.appending(path: "libexec/mobilebuildmcp-server"), to: plugin.appending(path: "libexec/mobilebuildmcp-server"))
        try write("#!/bin/sh\necho \"cwd=$(pwd -P) developer=${DEVELOPER_DIR:-none}\"\n", to: base.appending(path: "fakemcp/mobilebuildmcp"))
    }

    func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    var asked: URL { base.appending(path: "asked") }

    /// The xcrew CLI as the launcher finds it, answering `xcode --developer-dir` with `script`, and, given `setup`, a
    /// worktree's automatic setup with it, after noting in `asked` that it was asked.
    func xcrew(_ script: String, setup: String? = nil) throws {
        let setupCall = setup.map { "[ \"$*\" = \"--if-built setup --worktree --no-simulator --auto\" ] && { echo \"$*\" >> \"\(asked.path)\"; \($0); }\n" } ?? ""
        try write("#!/bin/sh\n\(setupCall)[ \"$*\" = \"--if-built xcode --developer-dir\" ] || exit 9\n\(script)\n", to: plugin.appending(path: "libexec/xcrew"))
    }

    func pin() throws {
        try "26.4\n".write(to: project.appending(path: ".xcode-version"), atomically: true, encoding: .utf8)
    }

    /// What the fake server printed, and what the launcher printed to standard error, which Claude Code logs for a server.
    func start(in folder: URL? = nil) async throws -> (output: String, errors: String) {
        let process = Process()
        process.executableURL = plugin.appending(path: "libexec/mobilebuildmcp-server")
        process.arguments = [(folder ?? project).path]
        process.environment = ["PATH": "\(base.appending(path: "fakemcp").path):/usr/bin:/bin", "HOME": base.path, "XCREW_CACHE": cache.path]
        process.standardInput = FileHandle.nullDevice
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        try await ShimTests.runToEnd(process)
        let read = { (pipe: Pipe) in String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) }
        return (read(output), read(errors))
    }

    /// The project's real path, as the launcher's `pwd -P` prints it.
    func real() async throws -> String {
        try await ShimTests.physicalPath(project)
    }

    /// The launcher's record for the project: below `launches`, at its real path, with a suffix, so a project inside
    /// another has a record of its own beside the folder of the other's.
    func recordPath(of folder: URL? = nil) async throws -> String {
        cache.path + "/launches" + (try await ShimTests.physicalPath(folder ?? project)) + ".launch"
    }

    func record() async throws -> String? {
        try? String(contentsOfFile: try await recordPath(), encoding: .utf8)
    }

    @Test func aPinnedXcodeTheCLINamesIsTheServersDeveloperFolder() async throws {
        try pin()
        try xcrew("echo /Apps/Xcode-26.4.app/Contents/Developer")
        let started = try await start()
        #expect(started.output == "cwd=\(try await real()) developer=/Apps/Xcode-26.4.app/Contents/Developer\n")
        #expect(try await record() == "applied /Apps/Xcode-26.4.app/Contents/Developer\n")
        #expect(started.errors == "")
    }

    /// The CLI's first build takes seconds: the launcher never starts one, and says so.
    @Test func aCLINotYetBuiltLeavesTheServerAsWithoutAPinAndSaysWhy() async throws {
        try pin()
        try xcrew("exit 75")
        #expect(try await start().output == "cwd=\(try await real()) developer=none\n")
        #expect(try await record() == "not built\n")
    }

    /// The launcher waits for the pin's answer however long it takes: here the CLI answers only once the test lets it, and
    /// any `sleep` returns at once, so a timer of the launcher's own would have stopped it first.
    @Test func thePinIsAppliedHoweverLongItsReadTakes() async throws {
        try pin()
        let started = base.appending(path: "started"), release = base.appending(path: "release")
        try write("#!/bin/sh\nexit 0\n", to: base.appending(path: "fakemcp/sleep"))
        try xcrew("touch \"\(started.path)\"; while [ ! -e \"\(release.path)\" ]; do /bin/sleep 0.01; done; echo /Apps/Xcode-26.4.app/Contents/Developer")
        let launcher = Task { try await start() }
        try await until { FileManager.default.fileExists(atPath: started.path) }
        FileManager.default.createFile(atPath: release.path, contents: nil)
        #expect(try await launcher.value.output == "cwd=\(try await real()) developer=/Apps/Xcode-26.4.app/Contents/Developer\n")
        #expect(try await record() == "applied /Apps/Xcode-26.4.app/Contents/Developer\n")
    }

    @Test func aPinNoInstalledXcodeMatchesIsRecorded() async throws {
        try pin()
        try xcrew("exit 4")
        #expect(try await start().output == "cwd=\(try await real()) developer=none\n")
        #expect(try await record() == "no match\n")
    }

    /// Without a pin the CLI isn't asked, and an earlier start's record goes: the server no longer has its Xcode.
    @Test func withoutAPinTheCLIIsNotAskedAndTheOldRecordGoes() async throws {
        try xcrew("echo asked >> \"\(base.path)/asked\"; exit 3")
        let path = try await recordPath()
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try "applied /Apps/Xcode-26.4.app/Contents/Developer\n".write(toFile: path, atomically: true, encoding: .utf8)
        #expect(try await start().output == "cwd=\(try await real()) developer=none\n")
        #expect(!FileManager.default.fileExists(atPath: base.appending(path: "asked").path))
        #expect(try await record() == nil)
    }

    /// A CLI that fails isn't one that took too long: the doctor names what happened.
    @Test func aCLIThatFailsIsRecordedAsFailing() async throws {
        try pin()
        try xcrew("exit 1")
        #expect(try await start().output == "cwd=\(try await real()) developer=none\n")
        #expect(try await record() == "failed 1\n")
    }

    /// A project inside another, each started in its turn, keeps a record of its own.
    @Test func aProjectInsideAnotherHasItsOwnRecord() async throws {
        try pin()
        try xcrew("echo /Apps/Xcode-26.4.app/Contents/Developer")
        _ = try await start()
        let inner = project.appending(path: "ios")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try "26.4\n".write(to: inner.appending(path: ".xcode-version"), atomically: true, encoding: .utf8)
        _ = try await start(in: inner)
        #expect(try String(contentsOfFile: try await recordPath(of: inner), encoding: .utf8) == "applied /Apps/Xcode-26.4.app/Contents/Developer\n")
        #expect(try await record() == "applied /Apps/Xcode-26.4.app/Contents/Developer\n")
    }

    /// The xcrew CLI as the launcher finds it, with no pin to give, answering the worktree's setup, when it succeeds, by
    /// writing a config where it runs.
    func setupCLI(succeeds: Bool = true) throws {
        try xcrew("exit 3", setup: succeeds ? "mkdir -p .mobilebuildmcp && printf 'schemaVersion: 1\\n' > .mobilebuildmcp/config.yaml; exit 0" : "echo failed >&2; exit 1")
    }

    /// The main checkout's config, with the marker xcrew writes beside it.
    func managedConfig(in main: URL) throws {
        try write("schemaVersion: 1\n", to: main.appending(path: ".mobilebuildmcp/config.yaml"))
        try write("", to: main.appending(path: ".mobilebuildmcp/.xcrew-managed"))
    }

    @Test func aWorktreeWithoutAConfigTakesOneBeforeTheServerStarts() async throws {
        try setupCLI()
        try write("#!/bin/sh\n[ -e .mobilebuildmcp/config.yaml ] && echo 'started with a config' || echo 'started without one'\n", to: base.appending(path: "fakemcp/mobilebuildmcp"))
        try await GitRepository.withWorktree { main, worktree in
            try managedConfig(in: main)
            let started = try await start(in: worktree)
            #expect(started.output == "started with a config\n")
            #expect(try String(contentsOf: asked, encoding: .utf8) == "--if-built setup --worktree --no-simulator --auto\n")
            #expect(FileManager.default.fileExists(atPath: worktree.appending(path: ".mobilebuildmcp/config.yaml").path))
            #expect(started.errors == "")
        }
    }

    /// The marker without a config there, so only being the main checkout keeps the CLI unasked.
    @Test func aMainCheckoutDoesntAsk() async throws {
        try setupCLI()
        try await GitRepository.withWorktree { main, _ in
            try write("", to: main.appending(path: ".mobilebuildmcp/.xcrew-managed"))
            _ = try await start(in: main)
        }
        #expect(!FileManager.default.fileExists(atPath: asked.path))
    }

    /// A main checkout whose config xcrew didn't write has nothing the CLI would copy, so no launch pays for asking.
    @Test func aWorktreeOfAMainCheckoutWithoutXcrewsConfigDoesntAsk() async throws {
        try setupCLI()
        try await GitRepository.withWorktree { main, worktree in
            try write("schemaVersion: 1\n", to: main.appending(path: ".mobilebuildmcp/config.yaml"))
            _ = try await start(in: worktree)
        }
        #expect(!FileManager.default.fileExists(atPath: asked.path))
    }

    /// A project a folder down in its repository looks for xcrew's marker in the same folder of the main checkout, not at
    /// its top.
    @Test(arguments: [("ios", true), ("", false)])
    func aProjectInASubfolderLooksBesideTheMainCheckoutsSame(_ marked: String, asks: Bool) async throws {
        try setupCLI()
        try await GitRepository.withWorktree { main, worktree in
            try managedConfig(in: main.appending(path: marked))
            _ = try await start(in: worktree.appending(path: "ios"))
        }
        #expect(FileManager.default.fileExists(atPath: asked.path) == asks)
    }

    /// The launcher finds the main checkout's folder where the CLI does, so it asks exactly where the CLI would copy.
    @Test func theLauncherLooksWhereTheCLIFindsTheMainCheckout() async throws {
        try setupCLI()
        try await GitRepository.withWorktree { _, worktree in
            let project = Project(root: worktree.appending(path: "ios"))
            let main = try #require(await Worktree.mainCheckout(of: project, using: SystemCommandRunner()))
            try write("", to: Project(root: main).managedMarker)
            _ = try await start(in: project.root)
        }
        #expect(FileManager.default.fileExists(atPath: asked.path))
    }

    @Test func aFolderOutsideGitDoesntAsk() async throws {
        try setupCLI()
        _ = try await start()
        #expect(!FileManager.default.fileExists(atPath: asked.path))
    }

    @Test func aWorktreeWithAConfigDoesntAsk() async throws {
        try setupCLI()
        try await GitRepository.withWorktree { main, worktree in
            try managedConfig(in: main)
            try write("schemaVersion: 1\n", to: worktree.appending(path: ".mobilebuildmcp/config.yaml"))
            _ = try await start(in: worktree)
        }
        #expect(!FileManager.default.fileExists(atPath: asked.path))
    }

    /// A setup that fails leaves the server to start as before, and says nothing where Claude Code logs the server.
    @Test func aFailedSetupStillStartsTheServerQuietly() async throws {
        try setupCLI(succeeds: false)
        try await GitRepository.withWorktree { main, worktree in
            try managedConfig(in: main)
            let started = try await start(in: worktree)
            #expect(started.output.hasPrefix("cwd="))
            #expect(FileManager.default.fileExists(atPath: asked.path))
            #expect(started.errors == "")
        }
    }

    /// A pin inside a dependency or a hidden folder is a vendored project's, not this one's: the CLI isn't asked.
    @Test func aVendoredProjectsPinIsNotThisOnes() async throws {
        try xcrew("echo asked >> \"\(base.path)/asked\"; exit 3")
        for folder in ["Pods/Charts", "node_modules/kit", ".build/checkouts"] {
            try FileManager.default.createDirectory(at: project.appending(path: folder), withIntermediateDirectories: true)
            try "16.0\n".write(to: project.appending(path: "\(folder)/.xcode-version"), atomically: true, encoding: .utf8)
        }
        #expect(try await start().output == "cwd=\(try await real()) developer=none\n")
        #expect(!FileManager.default.fileExists(atPath: base.appending(path: "asked").path))
    }
}
