import Foundation

/// A linked git worktree, as `git worktree add` or Claude Code's `--worktree` makes one, and the main checkout it belongs
/// to. Setup keeps `.mobilebuildmcp/` out of git, so a worktree starts without the main checkout's config
/// (docs/findings.md, *Worktree sessions*).
public enum Worktree {
    /// The CLI's arguments that write a worktree's config from its main checkout's.
    public static let setupArguments = "setup --worktree"

    /// Said at the start, and by the mod with the session's first MobileBuildMCP build or test, in a worktree that
    /// `takesMainConfig`: a fact and the setup that copies the main checkout's config, never an instruction.
    public static func setupOffer(_ cli: CLICommand) -> String {
        "This worktree has no MobileBuildMCP config of its own yet; `\(cli(setupArguments))` writes one from the main checkout's."
    }

    /// Said where `setupOffer` would be when the main checkout's config is xcrew's and unedited, which the session's
    /// start copies on its own (`WorktreeAutoSetup`): a setup run beside it would make a second simulator.
    public static let settingUp = "This worktree has no MobileBuildMCP config yet; this session's start is copying the main checkout's in the background, with simulators of its own for those it names, and says what it wrote."

    /// Whether `project` is a linked worktree with no config whose main checkout has one that names a scheme to build.
    public static func takesMainConfig(_ project: Project, using runner: any CommandRunning) async -> Bool {
        await mainConfigTaken(by: project, using: runner) != nil
    }

    /// The main checkout's folder, where `takesMainConfig`.
    public static func mainConfigTaken(by project: Project, using runner: any CommandRunning) async -> Project? {
        guard !project.hasMobileBuildMCPConfig, let main = await mainCheckout(of: project, using: runner).map({ Project(root: $0) }) else { return nil }
        return main.hasSchemeToBuild ? main : nil
    }

    /// The folder in the main checkout that matches `project`'s in its linked worktree: the main checkout's top level, and
    /// the same folder below it when the project sits a folder down. Nil in a main checkout, in a worktree of a bare
    /// repository, which has no main checkout, and outside git.
    public static func mainCheckout(of project: Project, using runner: any CommandRunning) async -> URL? {
        await checkout(of: project, using: runner).map { $0.main.appending(path: $0.prefix) }
    }

    /// The main checkout's top level, and the project's folder below a checkout's top: empty when the project is at it.
    /// Nil where `mainCheckout` is.
    public static func checkout(of project: Project, using runner: any CommandRunning) async -> (main: URL, prefix: String)? {
        let ran = await runner.run("git", "-C", project.root.path, "rev-parse", "--path-format=absolute", "--git-dir", "--git-common-dir", "--show-prefix")
        let lines = ran.stdout.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard ran.succeeded, lines.count >= 2,
              ProjectLayout.canonical(URL(fileURLWithPath: lines[0])) != ProjectLayout.canonical(URL(fileURLWithPath: lines[1]))
        else { return nil }
        // The main worktree is the first `git worktree list` names; a bare repository's is marked `bare`.
        let listed = await runner.run("git", "-C", project.root.path, "worktree", "list", "--porcelain").stdout
        guard let first = checkouts(listed: listed).first, !first.isBare else { return nil }
        return (URL(fileURLWithPath: first.top), lines.count > 2 ? lines[2] : "")
    }

    /// Each checkout `git worktree list --porcelain` names, the main one first: its top folder, whether it's a bare
    /// repository's, whether git calls it prunable, its folder gone, and its branch, none when detached.
    static func checkouts(listed: String) -> [(top: String, isBare: Bool, isPrunable: Bool, branch: String?)] {
        listed.components(separatedBy: "\n\n").compactMap { block in
            let lines = block.split(separator: "\n")
            guard let top = lines.first(where: { $0.hasPrefix("worktree ") })?.dropFirst("worktree ".count) else { return nil }
            let branch = lines.first { $0.hasPrefix("branch refs/heads/") }.map { String($0.dropFirst("branch refs/heads/".count)) }
            return (String(top), lines.contains("bare"), lines.contains { $0.hasPrefix("prunable") }, branch)
        }
    }

    /// The main checkout's config as a worktree takes it, each path MobileBuildMCP reads (`ConfigRenderer.pathKeys`)
    /// reaching the worktree's own: one inside the main checkout written from the root instead; one outside it kept,
    /// except a DerivedData, which is left out, since every worktree would build into it; one written from the root
    /// already, as it is. The paths left out come back too.
    public static func config(from yaml: String, main: URL) -> (yaml: String, leftOut: [(key: String, path: String)]) {
        var leftOut: [(key: String, path: String)] = []
        var lines: [String] = []
        for line in yaml.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            guard let key = ConfigRenderer.pathKeys.first(where: { ConfigRenderer.value(of: $0, in: line) != nil }),
                  let value = ConfigRenderer.value(of: key, in: line), value.hasPrefix("/") || value.hasPrefix("~")
            else {
                lines.append(line)
                continue
            }
            let written = ConfigRenderer.relative(value, to: main)
            if written != value {
                lines.append(String(line.prefix { $0 == " " }) + "\(key): " + ConfigRenderer.quoted(written))
            } else if key == "derivedDataPath" {
                leftOut.append((key, value))
            } else {
                lines.append(line)
            }
        }
        return (lines.joined(separator: "\n"), leftOut)
    }
}
