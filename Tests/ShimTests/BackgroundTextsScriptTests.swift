import Foundation
import Testing

/// Runs the real `scripts/background-texts.sh` against a stand-in for Claude Code's executable, with a `libexec/xcrew` that
/// keeps what it's handed and answers as `xcrew report` does for a handle and a notification in today's shape. Whether
/// the real `xcrew report` reads them is the canary's to say, against the real executable.
@Suite struct BackgroundTextsScriptTests {
    let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The handle's and the notification's templates as Claude Code 2.1.314 carries them.
    static let current = #"hu="task-notification",AF="task-id",x3="tool-use-id",HU="task-type";var eje="output-file",Bw="status",x_="summary";"# +
        #"text:`MCP tool "${Hoe(e,n)}" started server-side task ${u}. It was moved to the background as task ${s} and keeps running on the server; you can keep working in the meantime. ${C}`}]}"# +
        "return _i({taskId:e.registryId,status:e.status,summary:Bt(n),body:`\n<result>\n${I1e(c,Zye()-o.length)}${o}\n</result>`})}"

    /// The same texts as Claude Code 2.1.348 stores them. The executable is compiled ahead of time, so the template
    /// literals are gone: the id is inserted after one string constant, and `. Reply to that message now` is the
    /// constant after the id. The notification's tags are folded into the shape it matches, and the result still sits
    /// between `<result>` lines.
    static let compiled = "It was moved to the background as task \u{0}. Reply to that message now\u{0}" +
        #"<task-notification>\n<task-id>([^<]+)</task-id>\n<status>"# +
        "\u{0}\n<result>\n\u{0}\n</result>\u{0}"

    /// How the stand-in `libexec/xcrew` answers: today's `xcrew report` for a handle and a notification.
    static let reads = #"print "{\"backgroundTask\":\"$1\"}" if /moved to the background as task ([A-Za-z0-9_-]+)/; print "{\"ok\":false}" if /<status>completed<\/status>.*<result>\n.+\n<\/result>/s"#

    func check(_ executable: String, xcrewReads: String = reads) async throws -> (status: Int32, errors: String, handed: String) {
        let root = FileManager.default.temporaryDirectory.appending(path: "xcrew-background-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        // A stand-in for the test bed's failed build: the stand-in xcrew reads only that a result sits in the notification.
        for folder in ["scripts", "libexec", "testbed/captures/field"] {
            try FileManager.default.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true)
        }
        try FileManager.default.copyItem(at: repository.appending(path: "scripts/background-texts.sh"), to: root.appending(path: "scripts/background-texts.sh"))
        try "\n🔨 Build\n\n❌ Build failed. (⏱️ 1.7s)\n".write(to: root.appending(path: "testbed/captures/field/type-error.txt"), atomically: true, encoding: .utf8)
        let xcrew = root.appending(path: "libexec/xcrew")
        try """
        #!/bin/sh
        tee -a "$(dirname "$0")/../handed.txt" | perl -0777 -ne '\(xcrewReads)'
        """.write(to: xcrew, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: xcrew.path)
        try Data(executable.utf8).write(to: root.appending(path: "claude"))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [root.appending(path: "scripts/background-texts.sh").path, root.appending(path: "claude").path]
        process.environment = ProcessInfo.processInfo.environment.merging(["XCREW_TESTBED": root.appending(path: "testbed").path]) { _, new in new }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        try await ShimTests.runToEnd(process)
        let handed = (try? String(contentsOf: root.appending(path: "handed.txt"), encoding: .utf8)) ?? ""
        return (process.terminationStatus, String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), handed)
    }

    @Test func theTextsAsClaudeCodeWritesThemAreRead() async throws {
        let result = try await check(Self.current)
        #expect(result.status == 0, "\(result.errors)")
        #expect(result.handed.hasPrefix(#"MCP tool "plugin:xcrew:MobileBuildMCP/build_sim" is still running after 120s. It was moved to the background as task canary7 and keeps running on the server; "#))
        #expect(result.handed.contains("<task-notification>\n<task-id>canary7</task-id>\n<status>completed</status>\n"))
    }

    @Test func theTextsStoredAsSeparateStringsAreRead() async throws {
        let result = try await check(Self.compiled)
        #expect(result.status == 0, "\(result.errors)")
        #expect(result.handed.hasPrefix(#"MCP tool "plugin:xcrew:MobileBuildMCP/build_sim" is still running after 120s. It was moved to the background as task canary7. Reply to that message now"#))
        #expect(result.handed.contains("<task-notification>\n<task-id>canary7</task-id>\n<status>completed</status>\n"))
    }

    @Test func aCompiledNotificationWithoutItsResultLinesFails() async throws {
        let result = try await check(Self.compiled.replacingOccurrences(of: "\n</result>", with: "</result>"))
        #expect(result.status == 1)
        #expect(result.errors == "Claude Code's executable no longer builds a task's notification with the task-id and status tags and its result between <result> lines: xcrew reads a backgrounded call's result there, so read the new notification and update TaskNotification and scripts/background-texts.sh\n")
    }

    @Test func aHandleWithoutTheWordsXcrewLooksForFails() async throws {
        let result = try await check(Self.current.replacingOccurrences(of: "It was moved to the background as task", with: "It now runs in the background as task"))
        #expect(result.status == 1)
        #expect(result.errors == "Claude Code's executable has no 'It was moved to the background as task ${…}' handle: xcrew finds a backgrounded call's task by those words, so read the new handle and update Report.backgroundTask and scripts/background-texts.sh\n")
    }

    @Test func aHandleWithTheWordsButNoTemplateSaysSo() async throws {
        let result = try await check("It was moved to the background as task ")
        #expect(result.status == 1)
        #expect(result.errors == "Claude Code's executable has the words 'It was moved to the background as task' but no template with them as text, so this check can't read the handle: rework scripts/background-texts.sh\n")
    }

    @Test func aNotificationWithoutItsResultLinesFails() async throws {
        let result = try await check(Self.current.replacingOccurrences(of: "\n</result>`", with: "</result>`"))
        #expect(result.status == 1)
        #expect(result.errors == "Claude Code's executable no longer builds a task's notification with the task-id and status tags and its result between <result> lines: xcrew reads a backgrounded call's result there, so read the new notification and update TaskNotification and scripts/background-texts.sh\n")
    }

    @Test func aHandleXcrewNoLongerReadsFails() async throws {
        let result = try await check(Self.current, xcrewReads: #"print "{}""#)
        #expect(result.status == 1)
        #expect(result.errors.hasPrefix("xcrew didn't read the task in Claude Code's handle, which now reads \"MCP tool"))
    }
}
