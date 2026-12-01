import Foundation

/// What says a Tuist app was generated since a moment, whoever ran the generate: the time of its workspace's
/// `WorkspaceSettings.xcsettings`, which every `tuist generate` writes anew, even when the manifests didn't change
/// (docs/findings.md, *When a generated project is stale*). The mod reads it at a manifest edit and again before a build.
public enum GenerateStamp {
    /// The settings file a generate writes, inside a workspace bundle.
    static let settings = "xcshareddata/WorkspaceSettings.xcsettings"

    /// The stamp of the Tuist app in `app`, its folder from the root (empty or `.` for the root): the newest of its
    /// workspaces' settings times, in seconds since 1970; empty when it has none yet. Nil for any other app: nothing
    /// records what an XcodeGen generate writes each time.
    public static func of(app: String, in project: Project) -> String? {
        let folder = app.isEmpty || app == "." ? project.root : project.root.appending(path: app)
        guard ProjectLayout.tuistMarkers.contains(where: { FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }) else { return nil }
        let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let times = entries.filter { Project.isXcodeWorkspace($0.lastPathComponent) }.compactMap { workspace in
            (try? workspace.appending(path: settings).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }
        return times.max().map { String($0.timeIntervalSince1970) } ?? ""
    }
}
