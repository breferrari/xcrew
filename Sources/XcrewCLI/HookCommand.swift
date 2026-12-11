import Foundation
import XcrewCore

/// Entry points for Claude Code command hooks. Each reads the event on stdin and prints a reply
/// only when it has something to say.
struct HookCommand: Command {
    let name = "hook"
    let takesWords = true
    let usage = [
        "hook session-start   (hook) routing rules and what this project still lacks",
        "hook session-end     forgets what the ended session reported, run directly: the plugin's hook ends a session in libexec/xcrew, without the CLI",
        "hook worktree-setup  (hook, async, at startup and resume) setup's automatic worktree form, in a linked worktree: the main checkout's config, xcrew's and unedited, with simulators of its own, where the worktree has none or the launcher's copy",
    ]

    /// The hooks the plugin's `hooks/hooks.json` names.
    enum Hook: String, CaseIterable {
        case sessionStart = "session-start"
        case sessionEnd = "session-end"
        case worktreeSetup = "worktree-setup"
    }

    func run(_ invocation: Invocation) async throws -> Int32 {
        let named = invocation.arguments.positional.first
        guard let hook = named.flatMap(Hook.init(rawValue:)) else {
            throw UsageError(description: "unknown hook '\(named ?? "")'")
        }
        let event = HookEvent(json: await invocation.standardInput())
        let machine = invocation.context.machine
        let project = event.cwd.map { Project(root: URL(fileURLWithPath: $0, isDirectory: true), home: machine.home) } ?? invocation.context.project
        switch hook {
        case .sessionEnd:
            if let session = event.session { SessionStamp.remove(session, on: machine) }
        case .worktreeSetup:
            var said: [String] = []
            let retry = "`\(CLICommand(on: machine)(Worktree.setupArguments))` tries again"
            _ = await CLI.run(["setup", "--worktree", "--auto"], context: CheckContext(project: project, machine: machine), print: { said.append($0) }, printError: { said.append("xcrew: \($0); \(retry)") })
            if !said.isEmpty { invocation.print(HookReply(event: event, context: said.joined(separator: "\n")).json) }
        case .sessionStart:
            // Which version's rules this session was given, for the doctor to compare with the running one.
            if let session = event.session { SessionStamp.record(session, on: machine, .briefing, version: XcrewVersion.current) }
            let routing = machine.files.text(at: Self.pluginRoot(machine).appending(path: "context/routing.md")) ?? ""
            if let text = await SessionBriefing(project: project, machine: machine).text(routing: routing) {
                invocation.print(HookReply(event: event, context: text).json)
            }
        }
        return 0
    }

    /// Claude Code sets CLAUDE_PLUGIN_ROOT for plugin hooks; libexec/xcrew sets XCREW_ROOT.
    static func pluginRoot(_ machine: Machine) -> URL {
        URL(fileURLWithPath: machine.value("CLAUDE_PLUGIN_ROOT") ?? machine.value("XCREW_ROOT") ?? ".")
    }
}
