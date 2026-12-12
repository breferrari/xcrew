import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// What xcrew records about a project's work is kept as long as Claude Code keeps sessions: `cleanupPeriodDays`, which
/// the mod passes as `XCREW_KEPT_DAYS`, a whole number of at least 1, else its documented default of 30.
struct KeptDaysTests {
    @Test(arguments: [
        (nil, 30), ("45", 45), ("1", 1), ("0", 30), ("-3", 30), ("1.5", 30), ("ten", 30), ("", 30),
    ] as [(String?, Int)])
    func theAgeIsTheSettingsWholeNumberElseItsDefault(given: String?, days: Int) {
        let machine = CheckContext.fake(environment: given.map { ["XCREW_KEPT_DAYS": $0] } ?? [:]).machine
        #expect(KeptDays.on(machine) == days)
    }

    /// A run the mod didn't start, as the session-start hook or `xcrew look` from a terminal, keeps records for the days
    /// the mod last passed.
    @Test func aRunWithoutTheDaysTakesTheLastPassed() {
        let project = Project.temporary()
        #expect(KeptDays.on(CheckContext.fake(project: project, environment: ["XCREW_KEPT_DAYS": "90"]).machine) == 90)
        #expect(KeptDays.on(CheckContext.fake(project: project).machine) == 90)
        #expect(KeptDays.on(CheckContext.fake(project: project, environment: ["XCREW_KEPT_DAYS": "10"]).machine) == 10)
        #expect(KeptDays.on(CheckContext.fake(project: project).machine) == 10)
    }
}
