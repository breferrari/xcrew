import Foundation

/// The launcher's stamps: `roots<checkout>.key` in xcrew's cache, each naming the build its checkout uses, found as
/// `libexec/xcrew` finds them (`find -type f -name '*.key' ! -name '*.key.[0-9]*.key'`, a ManifestTest keeps them one):
/// regular files only, without a stamp the launcher is still writing as `<stamp>.<pid>.key`.
public enum LauncherStamps {
    /// Each stamp in `cache`, by the checkout it stamps.
    public static func all(in cache: URL) -> [String: URL] {
        let roots = cache.appending(path: "roots").resolvingSymlinksInPath()
        let walked = FileManager.default.enumerator(at: roots, includingPropertiesForKeys: [.isRegularFileKey])
        var stamps: [String: URL] = [:]
        while let entry = walked?.nextObject() as? URL {
            let file = entry.resolvingSymlinksInPath()
            guard file.path.hasPrefix(roots.path + "/"), file.lastPathComponent.hasSuffix(".key"),
                  file.lastPathComponent.firstMatch(of: /\.key\.[0-9].*\.key$/) == nil,
                  (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            stamps[String(file.path.dropFirst(roots.path.count).dropLast(".key".count))] = file
        }
        return stamps
    }
}
