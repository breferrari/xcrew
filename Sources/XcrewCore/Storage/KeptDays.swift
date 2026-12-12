import Foundation

/// How many days xcrew keeps what it records about a project's work (its card, failed tests' images and session stamps
/// here; its run times and ledgers in the mod): as long as Claude Code keeps the sessions that made them, its
/// `cleanupPeriodDays`. The mod reads the setting and passes it to the CLI as `XCREW_KEPT_DAYS`, which the CLI records
/// in its cache; a run without it, as the session-start hook, takes the days last recorded, else the setting's documented
/// default (docs/findings.md, *How long xcrew keeps a project's records*).
public enum KeptDays {
    static let variable = "XCREW_KEPT_DAYS"
    /// `cleanupPeriodDays`'s default.
    static let fallback = 30

    /// The days the mod passed, recorded for the runs it doesn't start; else the days last recorded; else the default.
    /// Either is a whole number of at least 1, as the setting takes.
    public static func on(_ machine: Machine) -> Int {
        let file = machine.cacheFolder.appending(path: "kept-days")
        let recorded = days(in: try? String(contentsOf: file, encoding: .utf8))
        guard let passed = days(in: machine.value(variable)) else { return recorded ?? fallback }
        if passed != recorded {
            try? FileManager.default.createDirectory(at: machine.cacheFolder, withIntermediateDirectories: true)
            try? Data(String(passed).utf8).write(to: file, options: .atomic)
        }
        return passed
    }

    private static func days(in text: String?) -> Int? {
        text.flatMap { Int($0) }.flatMap { $0 >= 1 ? $0 : nil }
    }
}
