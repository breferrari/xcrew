import Foundation

/// What says a Tuist app was generated since a moment, whoever ran the generate: every `tuist generate` writes its
/// workspace's shared settings and every shared scheme anew, even when the manifests didn't change (docs/findings.md,
/// *When a generated project is stale*). The mod reads it at a manifest edit and again before a build.
public enum GenerateStamp {
    /// The stamp of the Tuist app in `app`, its folder from the root (empty or `.` for the root): the newest of its
    /// workspaces' generate times, in seconds since 1970; empty when it has none yet. Nil for any other app: nothing
    /// records what an XcodeGen generate writes each time.
    public static func of(app: String, in project: Project) -> String? {
        let folder = app.isEmpty || app == "." ? project.root : project.root.appending(path: app)
        let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let layout = project.layout(.repository)
        guard entries.contains(where: { layout.isTuistManifest($0, countsByName: true) }) else { return nil }
        return entries.filter { Project.isXcodeWorkspace($0.lastPathComponent) }.compactMap(generated).max().map { String($0.timeIntervalSince1970) } ?? ""
    }

    /// When a generate last wrote `workspace`: the oldest of the shared files every generate writes, its settings and its
    /// shared schemes, so one written alone, as Xcode saves its settings or a scheme, doesn't move it. None without settings.
    static func generated(_ workspace: URL) -> Date? {
        let shared = workspace.appending(path: "xcshareddata")
        guard let settings = modified(shared.appending(path: "WorkspaceSettings.xcsettings")) else { return nil }
        let schemes = (try? FileManager.default.contentsOfDirectory(at: shared.appending(path: "xcschemes"), includingPropertiesForKeys: nil)) ?? []
        return ([settings] + schemes.filter { $0.pathExtension == "xcscheme" }.compactMap(modified)).min()
    }

    /// A file's modification time, or none when it can't be read.
    static func modified(_ file: URL) -> Date? {
        (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }
}
