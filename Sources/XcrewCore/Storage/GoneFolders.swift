import Foundation

/// Which folders are gone, as a worktree removed since: one rule for `xcrew gone`, the launcher (which repeats it in sh,
/// pinned by a ManifestTest) and `xcrew worktree prune`.
public enum GoneFolders {
    /// The folders the system says don't exist, whose parent folder still does, each on a volume that's mounted: a folder
    /// under `/Volumes/<name>` needs that volume among `mounted`, as a drive taken out leaves its folders unreachable but
    /// not gone, and anything else is on the startup volume. A removed worktree leaves the folder that held it, where an
    /// unmounted share's folders go with their mount. A folder that can't be looked at, as one macOS's privacy rules
    /// refuse, isn't gone, nor is a name that isn't an absolute path.
    public static func gone(_ folders: [String], mounted: Set<String>, files: any FileReading) -> [String] {
        folders.filter { folder in
            let parent = (folder as NSString).deletingLastPathComponent
            guard folder.hasPrefix("/"), files.isMissing(URL(fileURLWithPath: folder)), mounted.contains(parent) || !files.isMissing(URL(fileURLWithPath: parent)) else { return false }
            let parts = folder.split(separator: "/")
            guard parts.first == "Volumes", parts.count > 1 else { return true }
            return mounted.contains("/Volumes/\(parts[1])")
        }
    }
}
