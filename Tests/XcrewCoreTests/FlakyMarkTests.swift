import Foundation
import Testing
@testable import XcrewCore

/// A flaky mark turns green only after enough passes in a row that a test failing at any rate its runs allow, weighed by
/// how likely each is, would pass them all under 5% of the time (docs/findings.md, *Flaky or real*).
@Suite struct FlakyMarkTests {
    static func repeated(failed: Int, of runs: Int) -> ResultBundle.Repeated {
        let verdict: ResultBundle.Verdict = failed == 0 ? .passed : failed == runs ? .real : .flaky
        return .init(test: "Suite/test", failed: failed, passed: runs - failed, runs: runs, verdict: verdict)
    }

    /// The figures worked out by hand. After 1 failure in r runs the chance of n passes is r(r + 1) / ((r + n)(r + n + 1)):
    /// for 1 of 5, 30 / (24 × 25) = 0.05 exactly at 19, not under it, and 30 / (25 × 26) = 0.046 at 20, so 20; for 1 of 20,
    /// 420 / (91 × 92) = 0.0502 at 71 and 420 / (92 × 93) = 0.0491 at 72, so 72. After 2 of 5 it is
    /// 4 × 5 × 6 / ((4 + n)(5 + n)(6 + n)): 120 / (12 × 13 × 14) = 0.055 at 8 and 120 / (13 × 14 × 15) = 0.044 at 9, so 9.
    /// After 2 of 77, 76 × 77 × 78 / (208 × 209 × 210) = 456456 / 9129120 = 0.05 exactly at 132, which floating point
    /// rounds to just under it: not under, so 133.
    @Test(arguments: [(2, 5, 9), (1, 5, 20), (1, 20, 72), (2, 77, 133)])
    func thePassesNeededAreThoseThatWouldAllPassUnderFivePercentOfTheTime(failed: Int, runs: Int, needed: Int) {
        #expect(FlakyMark(test: "Suite/test", failed: failed, runs: runs, passes: 0).needed == needed)
    }

    @Test func aFlakyRunMarksTheTestWithItsRate() throws {
        let mark = try #require(FlakyMark.after(nil, Self.repeated(failed: 1, of: 5)))
        #expect(mark == FlakyMark(test: "Suite/test", failed: 1, runs: 5, passes: 0))
        #expect(!mark.isSettled)
    }

    /// Passes add up across repeated runs, and the mark settles once they reach the number needed.
    @Test func passesAddUpUntilEnough() throws {
        let found = FlakyMark(test: "Suite/test", failed: 1, runs: 5, passes: 0)
        let ten = try #require(FlakyMark.after(found, Self.repeated(failed: 0, of: 10)))
        #expect(ten == FlakyMark(test: "Suite/test", failed: 1, runs: 5, passes: 10))
        #expect(!ten.isSettled)
        let nineteen = try #require(FlakyMark.after(ten, Self.repeated(failed: 0, of: 9)))
        #expect(!nineteen.isSettled)
        let twenty = try #require(FlakyMark.after(nineteen, Self.repeated(failed: 0, of: 1)))
        #expect(twenty.passes == 20)
        #expect(twenty.isSettled)
    }

    /// A failure resets the passes, and folds every run since the mark, the passes included, into the rate.
    @Test func aFailureResetsThePassesAndFoldsIntoTheRate() throws {
        let passing = FlakyMark(test: "Suite/test", failed: 1, runs: 5, passes: 10)
        let failed = try #require(FlakyMark.after(passing, Self.repeated(failed: 1, of: 5)))
        #expect(failed == FlakyMark(test: "Suite/test", failed: 2, runs: 20, passes: 0))
        #expect(failed.needed == 35)
    }

    /// Failing every run takes the mark off; a run that says neither leaves the mark as it was; a test
    /// never marked isn't marked by passing.
    @Test func aRealFailureEndsTheMarkAndNothingElseStartsOne() {
        let mark = FlakyMark(test: "Suite/test", failed: 1, runs: 5, passes: 3)
        #expect(FlakyMark.after(mark, Self.repeated(failed: 5, of: 5)) == nil)
        #expect(FlakyMark.after(mark, .init(test: "Suite/test", failed: 0, passed: 0, runs: 5, verdict: .none)) == mark)
        #expect(FlakyMark.after(nil, Self.repeated(failed: 0, of: 5)) == nil)
    }
}
