import Foundation
import Testing
import XcrewTestSupport

/// Runs the real `libexec/xcrew` against a copy of the repository's layout, with a fake `swift` that
/// records each build and produces a stand-in binary.
@Suite struct ShimTests {
    let root: URL
    let cache: URL
    let log: URL
    let hashLog: URL
    let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    init() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "xcrew-shim-\(UUID().uuidString)")
        root = base.appending(path: "plugin")
        cache = base.appending(path: "cache")
        log = base.appending(path: "builds.log")
        hashLog = base.appending(path: "hashes.log")
        try FileManager.default.createDirectory(at: root.appending(path: "libexec"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: repository.appending(path: "libexec/xcrew"), to: root.appending(path: "libexec/xcrew"))
        try write("// swift-tools-version:6.0\n", to: "Package.swift")
        try write("print(1)\n", to: "Sources/xcrew/main.swift")

        // The fake swift writes a binary that prints its arguments and XCREW_ROOT.
        let fakeSwift = """
        #!/bin/sh
        echo build >> "\(log.path)"
        [ -n "${BUILD_SECONDS:-}" ] && sleep "$BUILD_SECONDS"
        # Held until the test writes a line to this FIFO: the build is still going when the test says.
        [ -n "${HOLD_BUILD:-}" ] && read -r _ < "$HOLD_BUILD"
        [ -n "${FAIL_BUILD:-}" ] && { echo "compile error" >&2; exit 1; }
        # What a real build prints once it's done, for a test that needs the build to say something.
        [ -n "${BUILD_SAYS:-}" ] && echo "$BUILD_SAYS"
        while [ $# -gt 0 ]; do [ "$1" = --scratch-path ] && scratch="$2"; shift; done
        mkdir -p "$scratch/release"
        printf '#!/bin/sh\\necho "ran $* root=$XCREW_ROOT"\\n' > "$scratch/release/xcrew"
        chmod +x "$scratch/release/xcrew"
        """
        try write(fakeSwift, to: "fakebin/swift", executable: true)
        // Counts the hashing of the sources, the cost a second run should skip.
        try write("""
        #!/bin/sh
        echo hash >> "\(hashLog.path)"
        # Stands for an edit saved while the sources are being hashed.
        # The sources are read in whole first, so the hash is of them as they were; then the edit lands, a second on, as
        # one saved after hashing began would. In that order every time: no wait decides it.
        if [ -n "${EDIT_DURING_HASH:-}" ]; then
          read_in=$(mktemp)
          cat > "$read_in"
          edited="\(root.appending(path: "Sources/xcrew/main.swift").path)"; echo "// edited" >> "$edited"; touch -A 01 "$edited"
          exec /usr/bin/shasum "$@" < "$read_in"
        fi
        exec /usr/bin/shasum "$@"
        """, to: "fakebin/shasum", executable: true)
    }

    func write(_ text: String, to path: String, executable: Bool = false) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        if executable { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
    }

    func shim(_ arguments: String..., environment: [String: String] = [:], input: String? = nil, in folder: URL? = nil) async throws -> (status: Int32, output: String, errors: String) {
        try await shim(arguments, environment: environment, input: input, in: folder)
    }

    func shim(_ arguments: [String], environment: [String: String] = [:], input: String? = nil, in folder: URL? = nil) async throws -> (status: Int32, output: String, errors: String) {
        let process = Process()
        process.currentDirectoryURL = folder
        if let input {
            let pipe = Pipe()
            process.standardInput = pipe
            try pipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            try pipe.fileHandleForWriting.close()
        }
        process.executableURL = root.appending(path: "libexec/xcrew")
        process.arguments = arguments
        process.environment = [
            "PATH": "\(root.appending(path: "fakebin").path):/usr/bin:/bin",
            "HOME": FileManager.default.temporaryDirectory.path,
            "XCREW_CACHE": cache.path,
        ].merging(environment) { $1 }
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        try await Self.runToEnd(process)
        let read = { (pipe: Pipe) in String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) }
        return (process.terminationStatus, read(output), read(errors))
    }

    /// The path with every symlink resolved, as `pwd -P` prints it (Foundation drops `/private`).
    static func physicalPath(_ url: URL) async throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/pwd")
        process.arguments = ["-P"]
        process.currentDirectoryURL = url
        let output = Pipe()
        process.standardOutput = output
        try await Self.runToEnd(process)
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    /// Awaits a process instead of blocking a thread with `waitUntilExit`: every suite shares one
    /// test process, and a blocked thread pool starves the tests that measure time.
    static func runToEnd(_ process: Process) async throws {
        let exit = AsyncStream<Void> { continuation in
            process.terminationHandler = { _ in continuation.finish() }
        }
        try process.run()
        for await _ in exit {}
    }

    /// What a fake `program` printed when `executable` started it: a server script, or the inline command it replaced.
    func startServer(_ executable: String, _ arguments: [String], faking program: String, as fake: String) async throws -> String {
        try write("#!/bin/sh\n\(fake)\n", to: "fakemcp/\(program)", executable: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = ["PATH": "\(root.appending(path: "fakemcp").path):/usr/bin:/bin"]
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        try await Self.runToEnd(process)
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    /// The plugin's server script starts MobileBuildMCP exactly as the `sh -c` line in `.mcp.json` did.
    @Test func theServerScriptStartsMobileBuildMCPAsTheInlineCommandDid() async throws {
        let project = root.appending(path: "project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let inline = #"cd "$1" && PATH="$PATH:/opt/homebrew/bin:/usr/local/bin" exec mobilebuildmcp mcp"#
        let fake = #"echo "cwd=$(pwd -P) args=$* path=$PATH""#
        let before = try await startServer("/bin/sh", ["-c", inline, "mobilebuildmcp", project.path], faking: "mobilebuildmcp", as: fake)
        let after = try await startServer(repository.appending(path: "libexec/mobilebuildmcp-server").path, [project.path], faking: "mobilebuildmcp", as: fake)
        #expect(before.contains("cwd=\(try await Self.physicalPath(project)) args=mcp path="))
        #expect(before.hasSuffix(":/opt/homebrew/bin:/usr/local/bin\n"))
        #expect(after == before)
    }

    /// The plugin's Xcode MCP script starts `xcrun mcpbridge`, as the server's inline command did.
    @Test func theXcodeServerScriptStartsTheBridgeAsTheManifestDid() async throws {
        let started = try await startServer(repository.appending(path: "libexec/xcode-mcp-server").path, [], faking: "xcrun", as: #"echo "args=$*""#)
        #expect(started == "args=mcpbridge\n")
    }

    func lines(in file: URL) -> Int {
        ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").count
    }

    var builds: Int { lines(in: log) }

    @Test func buildsOnFirstUseAndRunsTheBinary() async throws {
        let run = try await shim("doctor", "--list")
        #expect(run.status == 0)
        #expect(run.output == "ran doctor --list root=\(try await Self.physicalPath(root))\n")
        #expect(builds == 1)
    }

    /// The MobileBuildMCP launcher asks only of a build that's there: `--if-built` never starts one.
    @Test func ifBuiltRunsABuildThatIsThereAndNeverBuilds() async throws {
        let before = try await shim("--if-built", "xcode")
        #expect(before.status == 75)
        #expect(builds == 0)
        _ = try await shim("help")
        let after = try await shim("--if-built", "xcode")
        #expect(after.output == "ran xcode root=\(try await Self.physicalPath(root))\n")
        #expect(builds == 1)
    }

    @Test func reusesTheBuild() async throws {
        _ = try await shim("help")
        _ = try await shim("help")
        #expect(builds == 1)
    }

    @Test func rebuildsWhenTheSourcesChange() async throws {
        _ = try await shim("help")
        try write("print(2)\n", to: "Sources/xcrew/main.swift")
        _ = try await shim("help")
        #expect(builds == 2)
    }

    @Test func aFailedBuildFailsLoudlyAndCachesNothing() async throws {
        let failed = try await shim("help", environment: ["FAIL_BUILD": "1"])
        #expect(failed.status != 0)
        #expect(failed.errors.contains("compile error"))
        _ = try await shim("help")
        #expect(builds == 2)
    }

    @Test func buildOutputStaysOffStandardOutput() async throws {
        // Hooks print JSON on stdout; anything else there breaks the reply.
        let run = try await shim("help")
        #expect(!run.output.contains("build"))
    }
}

extension ShimTests {
    /// The builds in the cache: the folders named by a key, 16 hex characters, as the launcher names them.
    func keptBuilds() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: cache.path).filter { $0.wholeMatch(of: /[0-9a-f]{16}/) != nil })
    }

    /// Where the fake `stat` writes the paths it's asked about.
    var statLog: URL { cache.deletingLastPathComponent().appending(path: "stats.log") }

    /// A `stat` that writes each path it's asked about, and is held until a line reaches `HOLD_STAT` when that's set, as
    /// one on a share whose server went away hangs.
    func fakeStat() throws {
        try write("""
        #!/bin/sh
        echo "$*" >> "\(statLog.path)"
        [ -n "${HOLD_STAT:-}" ] && read -r _ < "$HOLD_STAT"
        exec /usr/bin/stat "$@"
        """, to: "fakebin/stat", executable: true)
    }

    /// The stamp the launcher keeps for `checkout`, holding the key of its build.
    func stampURL(for checkout: String) -> URL {
        cache.appending(path: "roots" + checkout + ".key")
    }

    /// A build a checkout's stamp names, and that stamp, for `checkout`, both `daysOld`.
    func stampedBuild(for checkout: String, key: String, daysOld: Double = 0) throws -> (stamp: URL, build: URL) {
        let stamp = stampURL(for: checkout)
        let build = cache.appending(path: key)
        try FileManager.default.createDirectory(at: stamp.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        try "\(key)\n".write(to: stamp, atomically: true, encoding: .utf8)
        for url in [stamp, build] { try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -daysOld * 86_400)], ofItemAtPath: url.path) }
        return (stamp, build)
    }

    /// A checkout's earlier build goes at its next build, as no stamp names it any more: a development clone switching
    /// back rebuilds.
    @Test func aRebuildRemovesTheBuildItReplaces() async throws {
        _ = try await shim("help")
        let first = try keptBuilds()
        try write("print(3)\n", to: "Sources/xcrew/main.swift")
        _ = try await shim("help")
        let second = try keptBuilds()
        #expect(first.count == 1)
        #expect(second.count == 1)
        #expect(second.isDisjoint(with: first))
    }

    /// Another checkout's build is kept while that checkout is there, however long it's gone unused, so the installed
    /// plugin and a development clone don't rebuild in turn.
    @Test func aLiveCheckoutsStampAndBuildStayHoweverOld() async throws {
        let clone = cache.deletingLastPathComponent().appending(path: "clone")
        try FileManager.default.createDirectory(at: clone, withIntermediateDirectories: true)
        let kept = try stampedBuild(for: clone.path, key: "2222222222222222", daysOld: 400)
        _ = try await shim("help")
        _ = try await shim("--prune-stamps")
        #expect(FileManager.default.fileExists(atPath: kept.stamp.path))
        #expect(FileManager.default.fileExists(atPath: kept.build.path))
    }

    /// A build no stamp names goes, however new, and so does its failure note; this checkout's own stays.
    @Test func aBuildNoStampNamesGoes() async throws {
        let unnamed = cache.appending(path: "3333333333333333")
        try FileManager.default.createDirectory(at: unnamed, withIntermediateDirectories: true)
        try "1-1\nerror\n".write(to: cache.appending(path: "3333333333333333.failed"), atomically: true, encoding: .utf8)
        _ = try await shim("help")
        #expect(try keptBuilds().count == 1)
        #expect(!FileManager.default.fileExists(atPath: unnamed.path))
        #expect(!FileManager.default.fileExists(atPath: cache.appending(path: "3333333333333333.failed").path))
    }
}

extension ShimTests {
    /// The cleanup removes builds alone, the folders named by a key no stamp names: xcrew's own folders beside them, as
    /// `sessions/` and `images/`, prune their own entries.
    @Test func aRebuildRemovesOnlyBuildsNotXcrewsOtherFolders() async throws {
        _ = try await shim("help")
        let stale = cache.appending(path: "0123456789abcdef")
        let others = ["sessions", "images", "cards", "phases"].map { cache.appending(path: $0) }
        for folder in [stale] + others {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try write("print(4)\n", to: "Sources/xcrew/main.swift")
        _ = try await shim("help")
        let left = Set(try FileManager.default.contentsOfDirectory(atPath: cache.path))
        #expect(!left.contains(stale.lastPathComponent))
        for folder in others { #expect(left.contains(folder.lastPathComponent), "\(folder.lastPathComponent) went with the old builds") }
    }
}

extension ShimTests {
    /// The lockf processes waiting on or holding the build's lock, by the command line the shim gives them.
    func onTheLock() async throws -> Int {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-f", "lockf -k \(cache.appending(path: ".build.lock").path) "]
        let output = Pipe()
        process.standardOutput = output
        try await Self.runToEnd(process)
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").count
    }

    /// A FIFO a stand-in reads before it goes on, released by `release`.
    func fifo(_ name: String) async throws -> URL {
        let path = cache.deletingLastPathComponent().appending(path: name)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mkfifo")
        process.arguments = [path.path]
        try await Self.runToEnd(process)
        return path
    }

    func release(_ fifo: URL) throws {
        let writer = try FileHandle(forWritingTo: fifo)
        try writer.write(contentsOf: Data("go\n".utf8))
        try writer.close()
    }

    /// The shim asked for its build, its build held until `hold` is released: the process, its pipes, and its own group,
    /// which a closed terminal or an ending session signals.
    /// `errors` takes its standard error in place of a pipe, and `saying` is what the build prints as it ends.
    func startHeldBuild(_ hold: URL, errors stream: FileHandle? = nil, saying: String? = nil) throws -> (process: Process, output: Pipe, errors: Pipe) {
        let process = Process()
        process.executableURL = root.appending(path: "libexec/xcrew")
        process.arguments = ["--binary-path"]
        process.environment = ["PATH": "\(root.appending(path: "fakebin").path):/usr/bin:/bin", "HOME": FileManager.default.temporaryDirectory.path, "XCREW_CACHE": cache.path, "HOLD_BUILD": hold.path]
            .merging(saying.map { ["BUILD_SAYS": $0] } ?? [:]) { $1 }
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = stream ?? errors
        try process.run()
        return (process, output, errors)
    }

    /// A build its caller stopped waiting on, as one a session started when the session ended and its terminal closed,
    /// still runs to its end and is put in place.
    @Test func aBuildWhoseCallerHasGoneIsStillPutInPlace() async throws {
        let hold = try await fifo("hold")
        let started = try startHeldBuild(hold)
        try await until { builds == 1 }
        // The caller goes: its group gets the hangup a closed terminal sends, and nothing reads what the build writes.
        #expect(kill(-started.process.processIdentifier, SIGHUP) == 0)
        try started.output.fileHandleForReading.close()
        try started.errors.fileHandleForReading.close()
        try release(hold)
        try await until { FileManager.default.isExecutableFile(atPath: (try? cachedBinary()) ?? "") }
        let again = try await shim("help")
        #expect(again.output.hasPrefix("ran help"))
        #expect(builds == 1, "the build was lost and ran again")
    }

    /// A build whose caller stopped reading, as Claude Code once a session has ended, still puts its binary in place:
    /// writing to a reader that's gone stops nothing.
    @Test func aBuildWhoseReaderHasGoneIsStillPutInPlace() async throws {
        let hold = try await fifo("hold"), stream = try await fifo("stderr")
        let reader = Process()
        reader.executableURL = URL(fileURLWithPath: "/bin/sh")
        reader.arguments = ["-c", "exec cat '\(stream.path)' > /dev/null"]
        try reader.run()
        let writer = try FileHandle(forWritingTo: stream)
        defer { try? writer.close() }
        let process = try startHeldBuild(hold, errors: writer, saying: "Build complete!").process
        try await until { builds == 1 }
        reader.terminate()
        try await until { !reader.isRunning }
        try release(hold)
        try await until { !process.isRunning }
        let again = try await shim("help")
        #expect(again.output.hasPrefix("ran help"))
        #expect(builds == 1, "the build was lost and ran again")
    }

    /// A build stopped outright, as by a person's Ctrl-C, leaves nothing behind: no output, no binary half put in place.
    @Test func aBuildStoppedOutrightLeavesNothingBehind() async throws {
        let hold = try await fifo("hold")
        let started = try startHeldBuild(hold)
        try await until { builds == 1 }
        #expect(kill(-started.process.processIdentifier, SIGTERM) == 0)
        try await until { !started.process.isRunning }
        // The build's own shim, which removes what it made as it ends, has ended too.
        try await until { await ShimTests.pgrep("--build-under-lock", in: root) == false }
        let left = try FileManager.default.contentsOfDirectory(atPath: cache.path).filter { $0.contains(".output-") || $0.hasSuffix(".partial") }
        #expect(left.isEmpty, "\(left)")
    }

    /// Whether a process whose command line holds both `text` and `folder`'s path is running.
    static func pgrep(_ text: String, in folder: URL) async -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-f", "\(folder.path).*\(text)"]
        process.standardOutput = FileHandle.nullDevice
        try? await runToEnd(process)
        return process.terminationStatus == 0
    }

    /// The build this checkout's sources name, where the shim puts it.
    func cachedBinary() throws -> String {
        let key = try FileManager.default.contentsOfDirectory(atPath: cache.path).first { $0.count == 16 && !$0.contains(".") } ?? ""
        return cache.appending(path: "\(key)/xcrew").path
    }

    /// What a build that was stopped outright left behind, its output and a binary not yet put in place, goes with the
    /// next build.
    @Test func whatAStoppedBuildLeftGoesWithTheNextBuild() async throws {
        _ = try await shim("help")
        let key = try FileManager.default.contentsOfDirectory(atPath: cache.path).first { $0.count == 16 && !$0.contains(".") } ?? ""
        try FileManager.default.removeItem(at: cache.appending(path: key))
        for left in ["\(key).output-4242", "\(key).output-4343", "0123456789abcdef.output-77", "\(key).failed.88"] { FileManager.default.createFile(atPath: cache.appending(path: left).path, contents: Data("Build complete!\n".utf8)) }
        try FileManager.default.createDirectory(at: cache.appending(path: key), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: cache.appending(path: "\(key)/xcrew.partial").path, contents: Data())
        let run = try await shim("help")
        #expect(run.output.hasPrefix("ran help"), "\(run.status) \(run.errors)")
        let left = try FileManager.default.contentsOfDirectory(atPath: cache.path).filter { $0.contains(".output-") || $0.contains(".failed.") }
        #expect(left.isEmpty, "\(left)")
        #expect(!FileManager.default.fileExists(atPath: cache.appending(path: "\(key)/xcrew.partial").path))
    }

    /// At session start the session hook and the mod both start the shim; after an update only one may build.
    @Test func twoFirstRunsAtOnceBuildOnce() async throws {
        let hold = try await fifo("hold")
        // The first run's build is held; the second starts only once it is, and the build is let go only once the second
        // waits on the lock, so the two always overlap.
        async let first = shim("help", environment: ["HOLD_BUILD": hold.path])
        try await until { builds == 1 }
        let secondDone = Flag()
        let second = Task {
            let run = try await shim("help")
            secondDone.set()
            return run
        }
        // The second waits on the lock, or, with no lock, builds and finishes: either ends the wait, and the build is let go.
        try await until { await ((try? onTheLock()) ?? 0) > 1 || secondDone.isSet }
        try release(hold)
        let runs = try await [first, second.value]
        #expect(runs[1].errors.contains("waiting for the CLI's build another run started"), "the second run didn't wait on the first's build")
        #expect(runs.allSatisfy { $0.status == 0 && $0.output.hasPrefix("ran help") })
        #expect(builds == 1)
    }

    /// A build that fails while other runs wait on it fails them too, with its reason: they don't each build again in turn.
    @Test func aBuildThatFailsWhileOthersWaitFailsThemWithoutBuildingAgain() async throws {
        let hold = try await fifo("hold")
        async let first = shim("help", environment: ["HOLD_BUILD": hold.path, "FAIL_BUILD": "1"])
        try await until { builds == 1 }
        let secondDone = Flag()
        let second = Task {
            let run = try await shim("help")
            secondDone.set()
            return run
        }
        try await until { await ((try? onTheLock()) ?? 0) > 1 || secondDone.isSet }
        try release(hold)
        let runs = try await [first, second.value]
        #expect(runs.allSatisfy { $0.status != 0 && $0.errors.contains("compile error") })
        #expect(builds == 1, "a waiting run built again")
    }

    /// A build's holder is told apart by the kernel, not by how a clock prints: one started under another language
    /// keeps its lock while it builds.
    @Test func aLiveBuildUnderAnotherLanguageKeepsItsLock() async throws {
        let hold = try await fifo("hold")
        async let first = shim("help", environment: ["HOLD_BUILD": hold.path, "LC_ALL": "de_DE.UTF-8"])
        try await until { builds == 1 }
        let secondDone = Flag()
        let second = Task {
            let run = try await shim("help", environment: ["LC_ALL": "C"])
            secondDone.set()
            return run
        }
        try await until { await ((try? onTheLock()) ?? 0) > 1 || builds > 1 || secondDone.isSet }
        try release(hold)
        let runs = try await [first, second.value]
        #expect(runs.allSatisfy { $0.status == 0 && $0.output.hasPrefix("ran help") })
        #expect(builds == 1, "a second build started beside the live one")
    }

    /// A build killed outright (SIGKILL runs no trap) holds nothing: the next run builds at once.
    @Test func aBuildKilledOutrightHoldsNoLock() async throws {
        let hold = try await fifo("hold")
        let first = Task { try await shim("help", environment: ["HOLD_BUILD": hold.path]) }
        try await until { builds == 1 }
        let kill = Process()
        kill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        kill.arguments = ["-9", "-f", root.path]
        try await Self.runToEnd(kill)
        _ = try await first.value
        let run = try await shim("help")
        #expect(run.status == 0 && run.output.hasPrefix("ran help"))
        #expect(builds == 2)
    }

    /// Two runs that find a dead build's lock build once between them: neither takes the lock from the other.
    @Test func twoRunsOnADeadBuildsLockBuildOnce() async throws {
        let holdRemove = try await fifo("hold-remove"), holdBuild = try await fifo("hold-build")
        let removals = cache.deletingLastPathComponent().appending(path: "removals.log")
        // Stops the first run just before it first removes a lock, so the second can take it in between.
        try write("""
        #!/bin/sh
        for last; do :; done
        if [ -n "${HOLD_RM:-}" ] && [ "${last##*/}" = .lock ] && [ ! -e "\(removals.path)" ]; then echo held >> "\(removals.path)"; read -r _ < "$HOLD_RM"; fi
        exec /bin/rm "$@"
        """, to: "fakebin/rm", executable: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        // A dead build's lock, as this version and the one before it leave one.
        try FileManager.default.createSymbolicLink(atPath: cache.appending(path: ".lock").path, withDestinationPath: "999999 Mon Jan 1 00:00:00 2024")
        FileManager.default.createFile(atPath: cache.appending(path: ".build.lock").path, contents: nil)
        let firstDone = Flag(), secondDone = Flag()
        let first = Task {
            let run = try await shim("help", environment: ["HOLD_RM": holdRemove.path])
            firstDone.set()
            return run
        }
        try await until { lines(in: removals) > 0 || firstDone.isSet }
        let second = Task {
            let run = try await shim("help", environment: ["HOLD_BUILD": holdBuild.path])
            secondDone.set()
            return run
        }
        try await until { builds > 0 && !firstDone.isSet || secondDone.isSet }
        if lines(in: removals) > 0 { try release(holdRemove) }
        try await until { firstDone.isSet || builds > 1 }
        if !secondDone.isSet { try release(holdBuild) }
        let runs = try await [first.value, second.value]
        #expect(runs.allSatisfy { $0.status == 0 && $0.output.hasPrefix("ran help") })
        #expect(builds == 1, "two builds ran at once")
    }
}

extension ShimTests {
    var hashes: Int { lines(in: hashLog) }

    /// The band asks once a second while a build runs; the key is worked out once, not on every call.
    @Test func laterRunsDontHashTheSourcesAgain() async throws {
        _ = try await shim("help")
        _ = try await shim("help")
        _ = try await shim("help")
        #expect(hashes == 1)
        #expect(builds == 1)
        // The key lives in the cache, not in the plugin folder, which may not be writable.
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: ".xcrew-key").path))
    }

    @Test func deletingASourceStillRebuilds() async throws {
        try write("print(4)\n", to: "Sources/xcrew/Extra.swift")
        _ = try await shim("help")
        try FileManager.default.removeItem(at: root.appending(path: "Sources/xcrew/Extra.swift"))
        _ = try await shim("help")
        #expect(builds == 2)
    }

    /// The mod asks for the build once per run, then runs it directly on its once-a-second path.
    @Test func itNamesTheBuildItWouldRun() async throws {
        let run = try await shim("--binary-path")
        #expect(run.status == 0)
        let path = run.output.trimmingCharacters(in: .newlines)
        #expect(path.hasPrefix(try await Self.physicalPath(cache)) || path.hasPrefix(cache.path))
        #expect(FileManager.default.isExecutableFile(atPath: path))
        #expect(builds == 1)
    }
}

extension ShimTests {
    /// Unpacking or `cp -p` sets a file's modification time back; its change time still says it's new.
    @Test func aSourceRestoredWithAnOldTimeStillRebuilds() async throws {
        _ = try await shim("help")
        let main = root.appending(path: "Sources/xcrew/main.swift")
        try "print(5)\n".write(to: main, atomically: false, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86_400)], ofItemAtPath: main.path)
        _ = try await shim("help")
        #expect(builds == 2)
    }

    /// The key is stamped with the time hashing began, so an edit saved meanwhile is seen next time.
    @Test func anEditSavedWhileHashingIsSeenNextTime() async throws {
        _ = try await shim("help", environment: ["EDIT_DURING_HASH": "1"])
        _ = try await shim("help")
        #expect(builds == 2)
    }
}

extension ShimTests {
    /// An installed plugin builds once a version: its 200 MB scratch folder speeds no later build, so it goes. A
    /// development clone keeps its own for the next edit's build.
    @Test func aPluginInstallsBuildLeavesNoScratchFolder() async throws {
        _ = try await shim("help")
        #expect(!FileManager.default.fileExists(atPath: cache.appending(path: "build").path))
        #expect(builds == 1)
    }

    @Test func aGitCheckoutKeepsItsScratchFolder() async throws {
        try FileManager.default.createDirectory(at: root.appending(path: ".git"), withIntermediateDirectories: true)
        _ = try await shim("help")
        #expect(FileManager.default.fileExists(atPath: cache.appending(path: "build/release/xcrew").path))
    }

    /// Each plugin version is a new checkout path with its own stamp: once Claude Code removes an old version's folder,
    /// a build's look after it drops its stamp, and the build it named goes at the next build, however new; this
    /// checkout's stay.
    @Test func aStampWhoseCheckoutIsGoneGoesWithItsBuild() async throws {
        let versions = cache.deletingLastPathComponent().appending(path: "plugins/cache/xcrew")
        try FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)
        let gone = try stampedBuild(for: versions.appending(path: "0.8.1").path, key: "1111111111111111")
        _ = try await shim("help")
        try await until { !FileManager.default.fileExists(atPath: gone.stamp.path) }
        try write("print(5)\n", to: "Sources/xcrew/main.swift")
        _ = try await shim("help")
        #expect(!FileManager.default.fileExists(atPath: gone.build.path))
        #expect(FileManager.default.fileExists(atPath: stampURL(for: try await Self.physicalPath(root)).path))
        #expect(try keptBuilds().count == 1)
    }

    /// A checkout whose folder above is missing too, or on a volume that isn't mounted, isn't gone: an unmounted share
    /// or drive takes its folders with it. Its stamp and build stay.
    @Test(arguments: ["missing-parent/xcrew/0.8.1", "/Volumes/xcrew-unmounted-0b1c2d3e"])
    func aCheckoutThatMayComeBackKeepsItsStampAndBuild(checkout: String) async throws {
        let path = checkout.hasPrefix("/") ? checkout : cache.deletingLastPathComponent().appending(path: checkout).path
        let kept = try stampedBuild(for: path, key: "4444444444444444", daysOld: 400)
        _ = try await shim("help")
        _ = try await shim("--prune-stamps")
        #expect(FileManager.default.fileExists(atPath: kept.stamp.path))
        #expect(FileManager.default.fileExists(atPath: kept.build.path))
    }

    /// A stamp another run is still writing, named for its process beside the stamp it will replace, isn't a stamp of
    /// its own: a build's cleanup leaves it to that run.
    @Test func aStampBeingWrittenIsLeftToItsWriter() async throws {
        let clone = cache.deletingLastPathComponent().appending(path: "clone")
        try FileManager.default.createDirectory(at: clone, withIntermediateDirectories: true)
        let writing = stampURL(for: clone.path + ".key.12345")
        try FileManager.default.createDirectory(at: writing.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "6666666666666666\n".write(to: writing, atomically: true, encoding: .utf8)
        _ = try await shim("--prune-stamps")
        #expect(FileManager.default.fileExists(atPath: writing.path))
    }

    /// A build that only a stamp still being written names is that run's to use: a build's cleanup leaves it.
    @Test func aBuildAStampBeingWrittenNamesStays() async throws {
        let writing = stampURL(for: cache.deletingLastPathComponent().appending(path: "clone").path + ".key.12345")
        try FileManager.default.createDirectory(at: writing.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "6666666666666666\n".write(to: writing, atomically: true, encoding: .utf8)
        let named = cache.appending(path: "6666666666666666")
        try FileManager.default.createDirectory(at: named, withIntermediateDirectories: true)
        _ = try await shim("help")
        #expect(FileManager.default.fileExists(atPath: named.path))
    }

    /// The build's cleanup under the lock reads the stamps alone and looks at no checkout: a folder on a share whose server
    /// went away could hang the look, and the lock every other build waits on with it.
    @Test func theCleanupUnderTheLockLooksAtNoCheckout() async throws {
        try fakeStat()
        let versions = cache.deletingLastPathComponent().appending(path: "plugins/cache/xcrew")
        try FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)
        let gone = try stampedBuild(for: versions.appending(path: "0.8.1").path, key: "1111111111111111")
        let unnamed = cache.appending(path: "3333333333333333")
        try FileManager.default.createDirectory(at: unnamed, withIntermediateDirectories: true)
        _ = try await shim("--build-under-lock", "7777777777777777", "")
        #expect(!FileManager.default.fileExists(atPath: statLog.path))
        #expect(FileManager.default.fileExists(atPath: gone.stamp.path))
        #expect(FileManager.default.fileExists(atPath: gone.build.path))
        #expect(!FileManager.default.fileExists(atPath: unnamed.path))
    }

    /// A look at the checkouts that hangs holds nothing up: the run ends, the lock is free for the next build, and the
    /// look goes on alone.
    @Test func aHungLookAtTheCheckoutsHoldsNothingUp() async throws {
        try fakeStat()
        let hold = try await fifo("stat-hold")
        let versions = cache.deletingLastPathComponent().appending(path: "plugins/cache/xcrew")
        try FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)
        let gone = try stampedBuild(for: versions.appending(path: "0.8.1").path, key: "1111111111111111")
        let first = try await shim("help", environment: ["HOLD_STAT": hold.path])
        #expect(first.status == 0)
        try await until { FileManager.default.fileExists(atPath: statLog.path) }
        try write("print(6)\n", to: "Sources/xcrew/main.swift")
        let second = try await shim("help", environment: ["HOLD_STAT": hold.path])
        #expect(second.status == 0)
        #expect(builds == 2)
        try release(hold)
        try await until { !FileManager.default.fileExists(atPath: gone.stamp.path) }
    }

    /// A checkout the launcher isn't let look at isn't gone: only one the system says doesn't exist is.
    @Test func aCheckoutThatCantBeLookedAtKeepsItsStampAndBuild() async throws {
        let locked = cache.deletingLastPathComponent().appending(path: "locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        let kept = try stampedBuild(for: locked.appending(path: "clone").path, key: "5555555555555555", daysOld: 400)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        _ = try await shim("help")
        _ = try await shim("--prune-stamps")
        #expect(FileManager.default.fileExists(atPath: kept.stamp.path))
        #expect(FileManager.default.fileExists(atPath: kept.build.path))
    }
}

/// The session hooks: Claude Code gives SessionEnd hooks 1.5 s in all, which a plugin's own `timeout` doesn't raise, and the
/// first answer waits on SessionStart's, so neither builds the CLI (docs/findings.md, *The session hooks*).
extension ShimTests {
    static let session = "0b1c2d3e-4f50-6172-8394-a5b6c7d8e9f0"
    static func event(_ name: String) -> String { #"{"hook_event_name":"\#(name)","session_id":"\#(session)","source":"startup"}"# }
    var stamp: URL { cache.appending(path: "sessions/\(Self.session)") }

    @Test func aSessionsEndWithNoBuildBuildsNothingAndHashesNothing() async throws {
        try FileManager.default.createDirectory(at: stamp, withIntermediateDirectories: true)
        try "0.14.1".write(to: stamp.appending(path: "briefing"), atomically: true, encoding: .utf8)
        let run = try await shim("hook", "session-end", input: Self.event("SessionEnd"))
        #expect(run.status == 0 && run.output.isEmpty)
        #expect(builds == 0 && hashes == 0)
        #expect(!FileManager.default.fileExists(atPath: stamp.path))
        // The stamp went aside whole and then went; nothing of it is left beside the others.
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: stamp.deletingLastPathComponent().path)) ?? []).isEmpty)
    }

    @Test func aSessionsStartWithNoBuildAnswersAtOnceAndBuildsNothing() async throws {
        let run = try await shim("hook", "session-start", input: Self.event("SessionStart"))
        #expect(run.status == 0)
        #expect(builds == 0)
        #expect(run.output.contains("being built"))
    }

    @Test func theLateStartBuildsAndBriefsWhenTheStartCouldnt() async throws {
        _ = try await shim("hook", "session-start", input: Self.event("SessionStart"))
        let late = try await shim("hook", "session-start", "--late", input: Self.event("SessionStart"))
        #expect(late.status == 0)
        #expect(builds == 1)
        #expect(late.output == "ran hook session-start root=\(try await Self.physicalPath(root))\n")
    }

    @Test func withABuildTheStartBriefsAndTheLateStartSaysNothing() async throws {
        _ = try await shim("help")
        let start = try await shim("hook", "session-start", input: Self.event("SessionStart"))
        let late = try await shim("hook", "session-start", "--late", input: Self.event("SessionStart"))
        #expect(start.output == "ran hook session-start root=\(try await Self.physicalPath(root))\n")
        #expect(late.status == 0 && late.output.isEmpty)
    }

    @Test func aLateStartThatRunsFirstLeavesTheBriefingToTheStart() async throws {
        _ = try await shim("help")
        let late = try await shim("hook", "session-start", "--late", input: Self.event("SessionStart"))
        let start = try await shim("hook", "session-start", input: Self.event("SessionStart"))
        #expect(late.output.isEmpty)
        #expect(start.output.hasPrefix("ran hook session-start"))
    }

    /// With a build there, the start briefs and leaves nothing a late start could take, whichever runs first.
    @Test func withABuildTheStartLeavesNothingDue() async throws {
        _ = try await shim("help")
        _ = try await shim("hook", "session-start", input: Self.event("SessionStart"))
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: cache.appending(path: "briefings").path)) ?? []).isEmpty)
    }

    /// A build that fails says so with the next turn, rather than the briefing the start promised, and leaves nothing due.
    @Test func aLateStartWhoseBuildFailsSaysSo() async throws {
        _ = try await shim("hook", "session-start", input: Self.event("SessionStart"))
        let late = try await shim("hook", "session-start", "--late", environment: ["FAIL_BUILD": "1"], input: Self.event("SessionStart"))
        #expect(late.status == 0)
        // An async hook's words reach Claude as its JSON's additionalContext.
        #expect(late.output.contains("couldn't be built") && late.output.contains(#""additionalContext""#))
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: cache.appending(path: "briefings").path)) ?? []).isEmpty)
    }

    /// A worktree's setup runs the CLI only in a linked worktree, where it could copy a config: elsewhere a session's
    /// start pays for no process and starts no build.
    @Test func aWorktreeSetupOutsideALinkedWorktreeRunsNothing() async throws {
        try await GitRepository.withWorktree { main, _ in
            let run = try await shim("hook", "worktree-setup", input: Self.event("SessionStart"), in: main)
            #expect(run.status == 0 && run.output.isEmpty)
            #expect(builds == 0)
        }
    }

    @Test func aWorktreeSetupInALinkedWorktreeRunsTheCLI() async throws {
        try await GitRepository.withWorktree { _, worktree in
            let run = try await shim("hook", "worktree-setup", input: Self.event("SessionStart"), in: worktree.appending(path: "ios"))
            #expect(run.status == 0)
            #expect(run.output.hasPrefix("ran hook worktree-setup"), "\(run.output)")
        }
    }

    /// A build that fails is the late start's to say; the worktree's setup ends quietly rather than as a hook error.
    @Test func aWorktreeSetupWhoseBuildFailsEndsQuietly() async throws {
        try await GitRepository.withWorktree { _, worktree in
            let run = try await shim("hook", "worktree-setup", environment: ["FAIL_BUILD": "1"], input: Self.event("SessionStart"), in: worktree)
            #expect(run.status == 0)
            #expect(run.output.isEmpty, "\(run.output)")
        }
    }


    @Test func aLateStartWhoseBuildFailsFirstStillSaysSo() async throws {
        let late = try await shim("hook", "session-start", "--late", environment: ["FAIL_BUILD": "1"], input: Self.event("SessionStart"))
        #expect(late.output.contains("couldn't be built"))
    }

    /// A briefing left due by a session that ended without its end hook, then resumed with a build there, isn't given
    /// twice: the start that briefs takes it.
    @Test func aBriefingLeftDueIsntGivenTwice() async throws {
        _ = try await shim("help")
        let briefings = cache.appending(path: "briefings")
        try FileManager.default.createDirectory(at: briefings, withIntermediateDirectories: true)
        try "".write(to: briefings.appending(path: "\(Self.session).due"), atomically: true, encoding: .utf8)
        let start = try await shim("hook", "session-start", input: Self.event("SessionStart"))
        let late = try await shim("hook", "session-start", "--late", input: Self.event("SessionStart"))
        #expect(start.output.hasPrefix("ran hook session-start"))
        #expect(late.output.isEmpty)
    }

    /// A briefing left due by a Claude Code that's gone, as one that crashed while the CLI built, is no start's of
    /// this one: a late start that runs first doesn't take it, and the start that briefs clears it.
    @Test func aBriefingAnEndedClaudeCodeLeftDueIsntGivenWhicheverStartRunsFirst() async throws {
        _ = try await shim("help")
        let briefings = cache.appending(path: "briefings")
        try FileManager.default.createDirectory(at: briefings, withIntermediateDirectories: true)
        for name in ["\(Self.session).due", "\(Self.session).due.4242"] {
            try "999999 Mon Jan 1 00:00:00 2024\n".write(to: briefings.appending(path: name), atomically: true, encoding: .utf8)
        }
        let late = try await shim("hook", "session-start", "--late", input: Self.event("SessionStart"))
        let start = try await shim("hook", "session-start", input: Self.event("SessionStart"))
        #expect(late.output.isEmpty)
        #expect(start.output.hasPrefix("ran hook session-start"))
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: briefings.path)) ?? []).isEmpty)
    }

    /// Two starts while the CLI builds, as a compaction during the first build, each leave their briefing due, and each
    /// late start gives one.
    @Test func twoStartsWhileTheCLIBuildsAreEachBriefed() async throws {
        let first = try await shim("hook", "session-start", input: Self.event("SessionStart"))
        let second = try await shim("hook", "session-start", input: Self.event("SessionStart"))
        #expect(first.output.contains("being built") && second.output.contains("being built"))
        let lates = [try await shim("hook", "session-start", "--late", input: Self.event("SessionStart")), try await shim("hook", "session-start", "--late", input: Self.event("SessionStart"))]
        #expect(lates.filter { $0.output.hasPrefix("ran hook session-start") }.count == 2)
    }

    /// A briefing its start left due is given, even when the build its start waited for landed before the late start
    /// began: the start said the briefing follows, so it does.
    @Test func aBriefingLeftDueIsGivenThoughTheBuildLandedFirst() async throws {
        let briefings = cache.appending(path: "briefings")
        _ = try await shim("hook", "session-start", input: Self.event("SessionStart"))
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: briefings.path)) ?? []).contains { $0.hasPrefix("\(Self.session).due") })
        _ = try await shim("help")
        let late = try await shim("hook", "session-start", "--late", input: Self.event("SessionStart"))
        #expect(late.output.hasPrefix("ran hook session-start"))
    }

    /// A session's end takes a briefing still due with its stamp.
    @Test func aSessionsEndTakesABriefingStillDue() async throws {
        _ = try await shim("hook", "session-start", input: Self.event("SessionStart"))
        _ = try await shim("hook", "session-end", input: Self.event("SessionEnd"))
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: cache.appending(path: "briefings").path)) ?? []).isEmpty)
    }

    /// A resume, a `/clear` or a compaction is a start of its own, briefed once again.
    @Test func eachStartIsBriefedOnce() async throws {
        var briefings = 0
        for _ in 0..<2 {
            let start = try await shim("hook", "session-start", input: Self.event("SessionStart"))
            let late = try await shim("hook", "session-start", "--late", input: Self.event("SessionStart"))
            briefings += [start, late].filter { $0.output.hasPrefix("ran hook session-start") }.count
        }
        #expect(briefings == 2)
    }
}
