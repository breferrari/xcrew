import Foundation

/// How many days xcrew keeps what it records about a project's work (its card, failed tests' images and session stamps
/// here; its run times and ledgers in the mod): as long as Claude Code keeps the sessions that made them, its
/// `cleanupPeriodDays`. The mod reads the setting and passes it to the CLI as `XCREW_KEPT_DAYS`; a run without it, as
/// the session-start hook, takes the setting's documented default (docs/findings.md, *How long xcrew keeps a project's
/// records*).
public enum KeptDays {
    static let variable = "XCREW_KEPT_DAYS"
    /// `cleanupPeriodDays`'s default.
    static let fallback = 30

    /// The days the mod passed, a whole number of at least 1 as the setting takes, else the default.
    public static func on(_ machine: Machine) -> Int {
        machine.value(variable).flatMap { Int($0) }.flatMap { $0 >= 1 ? $0 : nil } ?? fallback
    }
}
