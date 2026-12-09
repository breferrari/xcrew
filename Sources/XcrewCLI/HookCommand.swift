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
        "hook worktree-setup  (hook, async) a linked worktree whose main checkout's config is xcrew's and unedited gets that config with simulators of its own, as setup's worktree form run automatically gives it",
    ]
    static let hooks = ["session-start", "session-end", "worktree-setup"]

    func run(_ invocation: Invocation) async throws -> Int32 {
        let hook = invocation.arguments.positional.first
        guard let hook, Self.hooks.contains(hook) else {
            throw UsageError(description: "unknown hook '\(hook ?? "")'")
        }
        let event = HookEvent(json: await invocation.standardInput())
        let machine = invocation.context.machine
        let project = event.cwd.map { Project(root: URL(fileURLWithPath: $0, isDirectory: true), home: machine.home) } ?? invocation.context.project
        switch hook {
        case "session-end":
            if let session = event.session { SessionStamp.remove(session, on: machine) }
        case "worktree-setup":
            var said: [String] = []
            _ = await CLI.run(["setup", "--worktree", "--auto"], context: CheckContext(project: project, machine: machine), print: { said.append($0) }, printError: { said.append("xcrew: \($0); `xcrew setup --worktree` tries again") })
            if !said.isEmpty { invocation.print(HookReply(event: event, context: said.joined(separator: "\n")).json) }
        case "session-start":
            // Which version's rules this session was given, for the doctor to compare with the running one.
            if let session = event.session { SessionStamp.record(session, on: machine, .briefing, version: XcrewVersion.current) }
            let routing = machine.files.text(at: Self.pluginRoot(machine).appending(path: "context/routing.md")) ?? ""
            if let text = await SessionBriefing(project: project, machine: machine).text(routing: routing) {
                invocation.print(HookReply(event: event, context: text).json)
            }
        default:
            throw UsageError(description: "unknown hook '\(hook)'")
        }
        return 0
    }

    /// Claude Code sets CLAUDE_PLUGIN_ROOT for plugin hooks; bin/xcrew sets XCREW_ROOT.
    static func pluginRoot(_ machine: Machine) -> URL {
        URL(fileURLWithPath: machine.value("CLAUDE_PLUGIN_ROOT") ?? machine.value("XCREW_ROOT") ?? ".")
    }
}
