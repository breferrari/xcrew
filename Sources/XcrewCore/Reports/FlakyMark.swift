import Foundation

/// A test the ledger marks flaky: the repeated runs that saw it fail, folded together, and the passes in a row since its
/// last failure. It turns green only once those passes are enough that a test failing at any rate its runs allow,
/// weighed by how likely each is, would pass them all under 5% of the time (docs/findings.md, *Flaky or real*).
public struct FlakyMark: Sendable, Equatable, Codable {
    public let test: String
    /// The failures of every repeated run up to its last failure.
    public let failed: Int
    /// Those runs, the passes before the last failure included.
    public let runs: Int
    /// The passes in a row since the last failure, from repeated runs.
    public let passes: Int

    /// The chance below which passing every run counts as a fix: the usual significance level (Fisher, 1925).
    static let chance = 0.05

    /// Where a mark's passes come from, said with each count: only a repeated run's count, so a single pass leaves it as
    /// it was. The mod says it in the same words.
    public static let passesCountedFrom = "in repeated runs since"

    /// What the passes needed are, said once where they're listed; the mod says it in the same words.
    public static let neededMeaning = "Passes needed: how many passes in a row, in repeated runs, the ledger takes to call a flaky test fixed."

    public init(test: String, failed: Int, runs: Int, passes: Int) {
        self.test = test
        self.failed = failed
        self.runs = runs
        self.passes = passes
    }

    /// The passes in a row needed: the least `n` whose chance, over every failure rate weighed as `failed` of `runs` make
    /// it likely from a uniform prior (Laplace's rule of succession), falls under `chance`. That chance is the product of
    /// `(runs − failed + 1 + i) / (runs + 2 + i)` for `i` below `n`.
    public var needed: Int {
        guard runs > failed, failed > 0 else { return 1 }
        // A product exactly at `chance`, as 1 of 5 gives at 19, isn't under it: the margin keeps rounding from deciding that.
        var allPass = 1.0
        var passes = 0
        while allPass >= Self.chance * (1 - 1e-9) {
            allPass *= Double(runs - failed + 1 + passes) / Double(runs + 2 + passes)
            passes += 1
        }
        return passes
    }

    public var isSettled: Bool { passes >= needed }

    /// The mark after a repeated run of its test: a failing run folds into the rate with the passes before it and resets
    /// them, a run passing every time adds its runs to the passes. Failing every run leaves it marked no longer.
    /// A test never marked is marked only by a run that failed some of its runs.
    public static func after(_ mark: FlakyMark?, _ repeated: ResultBundle.Repeated) -> FlakyMark? {
        switch repeated.verdict {
        case .real: nil
        case .none: mark
        case .passed: mark.map { FlakyMark(test: $0.test, failed: $0.failed, runs: $0.runs, passes: $0.passes + repeated.runs) }
        case .flaky:
            FlakyMark(test: repeated.test, failed: (mark?.failed ?? 0) + repeated.failed, runs: (mark.map { $0.runs + $0.passes } ?? 0) + repeated.runs, passes: 0)
        }
    }

    enum CodingKeys: String, CodingKey {
        case test, failed, runs, passes, needed, settled
    }

    /// A mark the ledger kept before it counted passes has none.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(test: container.decode(String.self, forKey: .test), failed: container.decode(Int.self, forKey: .failed),
                      runs: container.decode(Int.self, forKey: .runs), passes: container.decodeIfPresent(Int.self, forKey: .passes) ?? 0)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(test, forKey: .test)
        try container.encode(failed, forKey: .failed)
        try container.encode(runs, forKey: .runs)
        try container.encode(passes, forKey: .passes)
        try container.encode(needed, forKey: .needed)
        try container.encode(isSettled, forKey: .settled)
    }
}
