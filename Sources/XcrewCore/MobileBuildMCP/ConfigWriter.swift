import CryptoKit
import Foundation

public enum ConfigWriter {
    public enum Outcome: Equatable, Sendable {
        /// Written, or already as it would be, with the old one's backup when `force` replaced it, and whether the part
        /// of the config only a restart loads changed: on the first write, and when that part did.
        case written(backup: URL?, serverChanged: Bool)
        /// A config xcrew didn't write was found and left as it was.
        case keptUnmanaged
        /// xcrew wrote it, but someone has edited its tool groups or server settings since; left as it was.
        case keptEdited
    }

    /// Writes the config unless one exists that xcrew didn't write, or whose tool groups or server settings were
    /// edited after xcrew wrote it; `force` replaces either, keeping a timestamped backup beside it.
    public static func write(
        _ answers: ProfileAnswers,
        to project: Project,
        simulatorIDs: [String: String] = [:],
        carried: CarriedDefaults = .init(),
        force: Bool = false,
        now: Date
    ) throws -> Outcome {
        try write(ConfigRenderer.render(answers, root: project.root, simulatorIDs: simulatorIDs, carried: carried), to: project, force: force, now: now)
    }

    /// Writes `yaml` as the config, under the same rules: a config xcrew didn't write, or one whose tool groups or server
    /// settings were edited since, is kept unless `force`. One replaced that differs from what xcrew last wrote is kept
    /// as a backup beside it. A config written is no longer the launcher's copy (`copiedMarker`) unless `copied`; then
    /// its mark goes down before the config, so no reader finds the copy without it.
    public static func write(_ yaml: String, to project: Project, force: Bool = false, copied: Bool = false, now: Date) throws -> Outcome {
        let fileManager = FileManager.default
        let config = project.mobileBuildMCPConfig
        let existing = try? Data(contentsOf: config)
        let marker = try? Data(contentsOf: project.managedMarker)
        let server = try? Data(contentsOf: project.serverMarker)
        let kept = keeping(existing, marker: marker, server: server)
        if let kept, !force { return kept }
        try fileManager.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
        if copied {
            try Data().write(to: project.copiedMarker)
        } else {
            try? fileManager.removeItem(at: project.copiedMarker)
        }

        var backup: URL?
        let content = Data(yaml.utf8)
        if kept != nil || (existing != content && changed(existing, since: marker)) {
            backup = try backUp(config, now: now)
        }
        // The doctor asks for a restart when the marker is newer than MobileBuildMCP, so the same config isn't written again.
        if existing == content, marker == Self.fingerprint(content) { return .written(backup: nil, serverChanged: false) }
        try content.write(to: config, options: .atomic)
        try Self.fingerprint(content).write(to: project.managedMarker, options: .atomic)
        let serverChanged = server.map { !serverPart(of: yaml, matches: $0) } ?? true
        if serverChanged { try serverFingerprint(of: yaml).write(to: project.serverMarker, options: .atomic) }
        return .written(backup: backup, serverChanged: serverChanged)
    }

    /// What setup does with the project's config without `force`: keeps one xcrew didn't write or one whose tool groups
    /// or server settings were edited since, or (nil) writes it. The doctor asks too, so its fix says `--force` where
    /// setup alone would keep the config.
    public static func keeping(_ project: Project) -> Outcome? {
        keeping(try? Data(contentsOf: project.mobileBuildMCPConfig), marker: try? Data(contentsOf: project.managedMarker), server: try? Data(contentsOf: project.serverMarker))
    }

    /// Whether the config differs from what xcrew last wrote, session defaults saved since included, or xcrew didn't
    /// write it; a marker from before the fingerprint can't tell, and says no.
    public static func changedSinceWritten(_ project: Project) -> Bool {
        changed(try? Data(contentsOf: project.mobileBuildMCPConfig), since: try? Data(contentsOf: project.managedMarker))
    }

    static func changed(_ content: Data?, since marker: Data?) -> Bool {
        guard let content else { return false }
        guard let marker else { return true }
        // Markers from before the fingerprint were empty: still xcrew's, still updated.
        return !marker.isEmpty && marker != fingerprint(content)
    }

    static func keeping(_ content: Data?, marker: Data?, server: Data?) -> Outcome? {
        // `changed` is true for a missing marker, so the unmanaged case passes this guard and is told apart next.
        guard changed(content, since: marker), let content else { return nil }
        guard marker != nil else { return .keptUnmanaged }
        // MobileBuildMCP saves session defaults into the config itself, so only the part a restart loads is compared.
        guard let server, !server.isEmpty else { return .keptEdited }
        return serverPart(of: String(decoding: content, as: UTF8.self), matches: server) ? nil : .keptEdited
    }

    /// Copies the config beside itself, under a name no earlier backup has: two writes can come within one second.
    static func backUp(_ config: URL, now: Date) throws -> URL {
        let stamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "")
        var backup = config.appendingPathExtension("backup-\(stamp)")
        var count = 1
        while FileManager.default.fileExists(atPath: backup.path) {
            count += 1
            backup = config.appendingPathExtension("backup-\(stamp)-\(count)")
        }
        try FileManager.default.copyItem(at: config, to: backup)
        return backup
    }

    /// The server part's text without its trailing newlines, whose count depends on what follows it in the file: a
    /// session section saved at the end, or blank lines before one.
    static func trimmedServerPart(of yaml: String) -> Substring {
        var part = Substring(ConfigRenderer.serverPart(of: yaml))
        while part.hasSuffix("\n") { part = part.dropLast() }
        return part
    }

    static func serverFingerprint(of yaml: String) -> Data {
        fingerprint(Data((trimmedServerPart(of: yaml) + "\n").utf8))
    }

    /// Whether `marker` holds the server part's fingerprint. A marker from before the trim holds the server part as it
    /// was, which ends in as many newlines as blank lines came before a session section.
    static func serverPart(of yaml: String, matches marker: Data) -> Bool {
        let part = trimmedServerPart(of: yaml)
        return [part, part + "\n", Substring(ConfigRenderer.serverPart(of: yaml))].contains { marker == fingerprint(Data($0.utf8)) }
    }

    /// What the marker holds: a hash of the config exactly as xcrew wrote it.
    static func fingerprint(_ content: Data) -> Data {
        Data(SHA256.hash(data: content).hex.utf8)
    }
}
