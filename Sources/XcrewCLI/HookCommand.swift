import Foundation
import XcrewCore

/// Entry points for Claude Code command hooks. Each reads the event on stdin and prints a reply
/// only when it has something to say.
struct HookCommand: Command {
    let name = "hook"
    let takesWords = true
    let usage = [
        "hook session-start   (hook) routing rules and what this project still lacks",
        "hook session-end     forgets what the ended session reported, run directly: the plugin's hook ends a session in bin/xcrew, without the CLI",
        "hook worktree-setup  (hook, async) gives a worktree that took the main checkout's config simulators of its own",
    ]
    static let hooks = ["session-start", "session-end", "worktree-setup"]

    func run(_ invocation: Invocation) async throws -> Int32 {
        let hook = invocation.arguments.positional.first
        guard let hook, Self.hooks.contains(hook) else {
            throw UsageError(description: "unknown hook '\(hook ?? "")'")
        }
        let event = HookEvent(json: await invocation.standardInput())
        let machine = invocation.context.machine
        if hook == "session-end" {
            if let session = event.session { SessionStamp.remove(session, on: machine) }
            return 0
        }
        let project = event.cwd.map { Project(root: URL(fileURLWithPath: $0, isDirectory: true), home: machine.home) } ?? invocation.context.project
        if hook == "worktree-setup" {
            var said: [String] = []
            let setup = SetupCommand()
            _ = try await setup.worktree(Invocation(
                arguments: try Arguments(["--worktree", "--auto"], for: setup), context: CheckContext(project: project, machine: machine),
                standardInput: { Data() }, print: { said.append($0) }
            ))
            if !said.isEmpty { invocation.print(HookReply(event: event, context: said.joined(separator: "\n")).json) }
            return 0
        }
        // Which version's rules this session was given, for the doctor to compare with the running one.
        if let session = event.session { SessionStamp.record(session, on: machine, .briefing, version: XcrewVersion.current) }
        let routing = machine.files.text(at: Self.pluginRoot(machine).appending(path: "context/routing.md")) ?? ""
        if let text = await SessionBriefing(project: project, machine: machine).text(routing: routing) {
            invocation.print(HookReply(event: event, context: text).json)
        }
        return 0
    }

    /// Claude Code sets CLAUDE_PLUGIN_ROOT for plugin hooks; bin/xcrew sets XCREW_ROOT.
    static func pluginRoot(_ machine: Machine) -> URL {
        URL(fileURLWithPath: machine.value("CLAUDE_PLUGIN_ROOT") ?? machine.value("XCREW_ROOT") ?? ".")
    }
}
