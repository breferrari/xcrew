import Foundation
import Testing
import XcrewTestSupport
@testable import XcrewCore

/// A list of names names every one, however many: a name left out would cost the reader a command to find it. The
/// briefing alone counts each plan's schemes, and `xcrew plans` names them.
@Suite struct NamedListTests {
    static let seven = (1...7).map { "T\($0)" }

    @Test func everyExpectedFailureIsNamed() {
        let note = ResultBundle.expectedFailuresNote(summary: #"{"expectedFailures":7}"#, names: Self.seven)
        #expect(note?.contains(": T1, T2, T3, T4, T5, T6 and T7. They count") == true, "\(note ?? "")")
    }

    @Test func everyFlakyOrFailingTestIsNamed() {
        let repeated = Self.seven.map { ResultBundle.Repeated(test: $0, failed: 2, passed: 1, runs: 3, verdict: .flaky) }
        let note = ResultBundle.repetitionsNote(repeated) ?? ""
        #expect(note.hasPrefix("xcrew: across 3 runs each: T1 is flaky, failing 2 of 3; T2 is flaky, failing 2 of 3; T3 is flaky, failing 2 of 3; T4 is flaky, failing 2 of 3; T5 is flaky, failing 2 of 3; T6 is flaky, failing 2 of 3; T7 is flaky, failing 2 of 3."), "\(note)")
    }

    @Test func everyWarningInChangedLinesIsNamed() {
        let warnings = Self.seven.map { ToolOutput.Warning(message: "unused \($0)", path: "/p/A.swift", line: 1) }
        let note = Report.warningsNote(warnings, of: 9) ?? ""
        #expect(note == "xcrew: 7 of 9 warnings are in lines this branch changed: A.swift:1 unused T1; A.swift:1 unused T2; A.swift:1 unused T3; A.swift:1 unused T4; A.swift:1 unused T5; A.swift:1 unused T6 and A.swift:1 unused T7.", "\(note)")
    }

    /// Sixty names, `T001` to `T060`: far past the five a list used to name.
    static let sixty = (1...60).map { "T" + String(repeating: "0", count: 3 - String($0).count) + String($0) }

    /// Every changed line not run, every target not reached, and every file outside the coverage or changed after it.
    @Test func coverageListsNameEveryItem() {
        let coverage = ChangedLineCoverage(
            lines: Dictionary(uniqueKeysWithValues: Self.sixty.map { ("/p/Lines\($0).swift", [3: false]) }),
            outside: Self.sixty.map { "/p/Outside\($0).swift" },
            unreached: Self.sixty.map { .init(target: "Target\($0)", files: 1) },
            stale: Self.sixty.map { "/p/Stale\($0).swift" }
        ).sentence ?? ""
        for name in Self.sixty {
            #expect(coverage.contains("Lines\(name).swift:3") && coverage.contains("Target\(name)") && coverage.contains("Outside\(name).swift") && coverage.contains("Stale\(name).swift"), "\(name): \(coverage)")
        }
        #expect(!coverage.contains("more"), "\(coverage)")
    }

    /// The schemes sharing a plan are each named in the note on a run of no tests and in `xcrew plans`; the briefing counts
    /// them.
    @Test func everySchemeSharingAPlanIsNamed() {
        let plan = TestPlans.Configured(plan: "App", schemes: Self.sixty, configurations: ["A", "B"])
        let sentence = plan.sentence
        #expect(Self.sixty.allSatisfy { sentence.contains("`\($0)`") } && !sentence.contains("more"), "\(sentence)")
    }

    @Test func theRunsFinishTimesAreEachNamed() {
        let finished = (1...60).map { Date(timeIntervalSince1970: 1_800_000_000 + Double($0) * 3_600) }
        let line = BranchCoverage(sentence: "all 3 changed lines that can run ran in these test runs.", finished: finished).line(lastCommit: nil)
        #expect(line.components(separatedBy: " UTC").count - 1 == 60, "\(line)")
        #expect(line.contains("2027-01-15 09:00 UTC") && line.contains("2027-01-17 20:00 UTC"), "\(line)")
    }

    @Test func everyConfigurationOfAPlanIsNamed() {
        let plan = TestPlans.Configured(plan: "App", schemes: ["App"], configurations: Self.seven)
        #expect(plan.sentence.contains("configurations: T1, T2, T3, T4, T5, T6 and T7."), "\(plan.sentence)")
    }

    @Test func everyCheckKeptOffThePromptIsNamed() {
        #expect(Doctor.problemsText(lines: [], kept: Self.seven).last == "Kept off the prompt: T1, T2, T3, T4, T5, T6 and T7. `/xcrew doctor` shows them.")
    }
}
