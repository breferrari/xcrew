import Foundation

/// An xcrew command as a note Claude reads names it: by the launcher's full path, since the Bash tool has no plugin
/// folder on its `PATH`. Text the person reads names `/xcrew <command>` instead. Without a root, as outside the
/// plugin, it's the bare name.
public struct CLICommand: Sendable {
    let launcher: String

    /// The bare name, as where no root is set.
    public static let bare = CLICommand(launcher: "xcrew")

    private init(launcher: String) {
        self.launcher = launcher
    }

    public init(on machine: Machine) {
        let root = machine.value("CLAUDE_PLUGIN_ROOT") ?? machine.value("XCREW_ROOT")
        launcher = root.map { URL(fileURLWithPath: $0).appending(path: "libexec/xcrew").path } ?? "xcrew"
    }

    /// The launcher, written as a shell reads it.
    public var word: String { ShellWord.word(launcher) }

    /// Where a fixed text, such as `context/routing.md`, names the launcher.
    public static let token = "{xcrew}"

    /// `text` with each `token` naming this launcher.
    public func filling(_ text: String) -> String { text.replacingOccurrences(of: Self.token, with: word) }

    /// The command line that runs xcrew with `arguments`, written as a shell reads them.
    public func callAsFunction(_ arguments: String) -> String {
        "\(word) \(arguments)"
    }
}
