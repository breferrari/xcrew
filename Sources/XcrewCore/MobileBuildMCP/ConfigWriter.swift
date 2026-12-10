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
        let kept = keeping(project)
        if let kept, !force { return kept }
        try fileManager.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
        if copied {
            try Data().write(to: project.copiedMarker)
        } else {
            try? fileManager.removeItem(at: project.copiedMarker)
        }

        var backup: URL?
        let content = Data(yaml.utf8)
        if kept != nil || (existing != content && changedSinceWritten(project)) {
            let stamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "")
            backup = config.appendingPathExtension("backup-\(stamp)")
            try fileManager.copyItem(at: config, to: backup!)
        }
        // The doctor asks for a restart when the marker is newer than MobileBuildMCP, so the same config isn't written again.
        if existing == content, marker == Self.fingerprint(content) { return .written(backup: nil, serverChanged: false) }
        try content.write(to: config, options: .atomic)
        try Self.fingerprint(content).write(to: project.managedMarker, options: .atomic)
        let serverChanged = (try? Data(contentsOf: project.serverMarker)).map { !serverPart(of: yaml, matches: $0) } ?? true
        if serverChanged { try serverFingerprint(of: yaml).write(to: project.serverMarker, options: .atomic) }
        return .written(backup: backup, serverChanged: serverChanged)
    }

    /// What setup does with the project's config without `force`: keeps one xcrew didn't write or one whose tool groups
    /// or server settings were edited since, or (nil) writes it. The doctor asks too, so its fix says `--force` where
    /// setup alone would keep the config.
    public static func keeping(_ project: Project) -> Outcome? {
        guard let content = try? Data(contentsOf: project.mobileBuildMCPConfig) else { return nil }
        guard let fingerprint = try? Data(contentsOf: project.managedMarker) else { return .keptUnmanaged }
        // Markers from before the fingerprint were empty: still xcrew's, still updated.
        if fingerprint.isEmpty || fingerprint == Self.fingerprint(content) { return nil }
        // MobileBuildMCP saves session defaults into the config itself, so only the part a restart loads is compared.
        guard let server = try? Data(contentsOf: project.serverMarker), !server.isEmpty else { return .keptEdited }
        return serverPart(of: String(decoding: content, as: UTF8.self), matches: server) ? nil : .keptEdited
    }

    /// Whether the config differs from what xcrew last wrote, session defaults saved since included, or xcrew didn't
    /// write it; a marker from before the fingerprint can't tell, and says no.
    public static func changedSinceWritten(_ project: Project) -> Bool {
        guard let content = try? Data(contentsOf: project.mobileBuildMCPConfig) else { return false }
        guard let fingerprint = try? Data(contentsOf: project.managedMarker) else { return true }
        return !fingerprint.isEmpty && fingerprint != Self.fingerprint(content)
    }

    /// The server part's text without its trailing newlines: it ends in one only when the file's last section is in it,
    /// which a session section saved at the end changes.
    static func trimmedServerPart(of yaml: String) -> Substring {
        var part = Substring(ConfigRenderer.serverPart(of: yaml))
        while part.hasSuffix("\n") { part = part.dropLast() }
        return part
    }

    static func serverFingerprint(of yaml: String) -> Data {
        fingerprint(Data((trimmedServerPart(of: yaml) + "\n").utf8))
    }

    /// Whether `marker` holds the server part's fingerprint; a marker from before the trim holds it with no newline or one.
    static func serverPart(of yaml: String, matches marker: Data) -> Bool {
        let part = trimmedServerPart(of: yaml)
        return [part, part + "\n"].contains { marker == fingerprint(Data($0.utf8)) }
    }

    /// What the marker holds: a hash of the config exactly as xcrew wrote it.
    static func fingerprint(_ content: Data) -> Data {
        Data(SHA256.hash(data: content).hex.utf8)
    }
}
