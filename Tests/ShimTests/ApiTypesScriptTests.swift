import Foundation
import Testing

/// Runs the real `scripts/api-types.sh` against a stand-in for `claude` that, as Claude Code does (docs/findings.md,
/// *Where the mod's API types come from*), writes the API types only when it runs under a
/// terminal, with onboarding done and its folder trusted in its config folder's `.claude.json`. It then waits to be
/// stopped, as an interactive session does.
@Suite struct ApiTypesScriptTests {
    let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let root = FileManager.default.temporaryDirectory.appending(path: "xcrew-api-types-\(UUID().uuidString)")

    static let files = ["claude-code/index.d.ts", "claude-code-tools/index.d.ts", "claude-code-mcp/index.d.ts", "tsconfig.json"]

    /// `writes`: the stand-in lays the types; `empties`: it creates them empty and exits; `ends`: it exits without
    /// creating them. Before it lays any, it starts a server of its own in its process group, as Claude Code starts a
    /// plugin's MCP servers, one that outlives the terminal closing.
    static func standIn(_ mode: String) -> String {
        """
        #!/bin/sh
        echo $$ > "$STAND_IN/pid"
        printf '%s\\n' "$*" > "$STAND_IN/arguments"
        printf '%s\\n' "$CLAUDE_CONFIG_DIR" > "$STAND_IN/config"
        cp "$CLAUDE_CONFIG_DIR/.claude.json" "$STAND_IN/claude.json" 2>/dev/null
        [ -t 0 ] || exit 3
        [ "\(mode)" = ends ] && exit 0
        grep -q '"hasCompletedOnboarding":true' "$CLAUDE_CONFIG_DIR/.claude.json" || exec sleep 600
        grep -qF "\\"$(pwd -P)\\":{\\"hasTrustDialogAccepted\\":true}" "$CLAUDE_CONFIG_DIR/.claude.json" || exec sleep 600
        (trap '' HUP; exec sleep 600) &
        echo $! > "$STAND_IN/server"
        for file in \(files.joined(separator: " ")); do
          mkdir -p ".claude-plugin/types/$(dirname "$file")"
          if [ "\(mode)" = empties ]; then : > ".claude-plugin/types/$file"; else echo '// Written by the stand-in.' > ".claude-plugin/types/$file"; fi
        done
        [ "\(mode)" = empties ] && exit 0
        exec sleep 600
        """
    }

    /// A copy of the script in a checkout of its own, reached through `through` when given (a symlink to it).
    func run(_ mode: String, through link: String? = nil) async throws -> (status: Int32, errors: String, checkout: URL) {
        let checkout = root.appending(path: "checkout")
        for folder in ["checkout/scripts", "checkout/.claude-plugin/types", "bin", "stand-in", "home"] {
            try FileManager.default.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true)
        }
        try FileManager.default.copyItem(at: repository.appending(path: "scripts/api-types.sh"), to: checkout.appending(path: "scripts/api-types.sh"))
        try "stale".write(to: checkout.appending(path: ".claude-plugin/types/stale.d.ts"), atomically: true, encoding: .utf8)
        let claude = root.appending(path: "bin/claude")
        try Self.standIn(mode).write(to: claude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        var start = checkout
        if let link {
            start = root.appending(path: link)
            try FileManager.default.createSymbolicLink(at: start, withDestinationURL: checkout)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [start.appending(path: "scripts/api-types.sh").path]
        process.environment = [
            "PATH": "\(root.appending(path: "bin").path):/usr/bin:/bin",
            "HOME": root.appending(path: "home").path,
            "STAND_IN": root.appending(path: "stand-in").path,
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        try await ShimTests.runToEnd(process)
        return (process.terminationStatus, String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), checkout)
    }

    func standInRecord(_ name: String) throws -> String {
        try String(contentsOf: root.appending(path: "stand-in/\(name)"), encoding: .utf8).trimmingCharacters(in: .newlines)
    }

    /// Whether the process whose id the stand-in recorded under `record` is still there once the script has returned.
    func isRunning(_ record: String = "pid") throws -> Bool {
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-o", "stat=", "-p", try standInRecord(record)]
        let output = Pipe()
        ps.standardOutput = output
        try ps.run()
        ps.waitUntilExit()
        let state = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return !state.isEmpty && !state.hasPrefix("Z")
    }

    @Test func itLaysTheTypesAndStopsTheSession() async throws {
        let result = try await run("writes")
        #expect(result.status == 0, "\(result.errors)")
        for file in Self.files {
            #expect(FileManager.default.fileExists(atPath: result.checkout.appending(path: ".claude-plugin/types/\(file)").path), "no \(file)")
        }
        #expect(!FileManager.default.fileExists(atPath: result.checkout.appending(path: ".claude-plugin/types/stale.d.ts").path), "an older file stayed")
        #expect(try standInRecord("arguments") == "--plugin-dir .")
        #expect(try !isRunning(), "the session it started is still running")
        #expect(try !isRunning("server"), "a server the session started is still running")
        #expect(result.errors == Self.waiting)
    }

    @Test func theAnswersGoToAThrowawayConfigFolderOnly() async throws {
        let result = try await run("writes")
        #expect(result.status == 0, "\(result.errors)")
        let config = try standInRecord("config")
        #expect(!config.isEmpty && !config.hasPrefix(root.appending(path: "home").path), "the session read the home folder's config")
        #expect(!FileManager.default.fileExists(atPath: config), "the throwaway config folder stayed")
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "home/.claude.json").path))
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "home/.claude").path))
    }

    @Test func aCheckoutReachedThroughASymlinkIsTrustedByItsRealPath() async throws {
        let result = try await run("writes", through: "link")
        #expect(result.status == 0, "\(result.errors)")
        #expect(FileManager.default.fileExists(atPath: result.checkout.appending(path: ".claude-plugin/types/claude-code/index.d.ts").path))
        #expect(try !isRunning())
    }

    @Test func aSessionThatEndsWithoutTheTypesFails() async throws {
        let result = try await run("ends")
        #expect(result.status == 1)
        #expect(result.errors == Self.waiting + Self.ended)
        #expect(!FileManager.default.fileExists(atPath: result.checkout.appending(path: ".claude-plugin/types/stale.d.ts").path))
    }

    @Test func emptyFilesAreNotTheTypesWritten() async throws {
        let result = try await run("empties")
        #expect(result.status == 1)
        #expect(result.errors == Self.waiting + Self.ended)
        #expect(try !isRunning("server"), "a server the session started is still running")
    }

    static let waiting = "api-types: waiting for 'claude --plugin-dir .' to write the API types; it's stopped once they're written.\n"
    static let ended = "api-types: claude ended before it wrote the API types into .claude-plugin/types/. Run 'claude --plugin-dir .' here interactively to see what it stops on.\n"
}
