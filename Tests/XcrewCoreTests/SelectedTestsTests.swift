import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// A run's `tests.selected`, which MobileBuildMCP 2.7.1 lists whole for a `-only-testing` or `-skip-testing` selection,
/// matched against its result bundle's test list: the test bed's nested Swift Testing suites, a parameterized test and
/// XCTest, each capture given a selection of its own tests and others.
@Suite(.enabled(if: Testbed.isCheckedOut, "no test bed"))
struct SelectedTestsTests {
    /// The report of `name`'s JSON, its `tests.selected` set to `selected`, completed in the background; its bundle's
    /// test list read when `listed`.
    static func tests(_ name: String, selected: [String], listed: Bool = true) async throws -> [String: Any] {
        var json = try #require(try Raw.capture(name)["structuredContent"] as? [String: Any])
        var data = try #require(json["data"] as? [String: Any])
        var tests = data["tests"] as? [String: Any] ?? [:]
        tests["selected"] = selected
        data["tests"] = tests
        json["data"] = data
        let text = String(decoding: try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
        let listing = listed ? ["xcrun xcresulttool get test-results tests --path \(try Raw.bundle(name)) --compact": CommandResult(status: 0, stdout: try Raw.file("\(name).tests.json"))] : [:]
        let report = await Report.make(kind: .test, notification: PassingNotificationTests.notification(text), log: nil, server: .mobileBuildMCP, home: Captured.home, runner: FakeRunner(responses: listing))
        return try #require(try PassingNotificationTests.data(of: report)["tests"] as? [String: Any])
    }

    /// Nested suites, `Outer/Inner/…` in the bundle, selected as `Inner/…`; a suite selected whole.
    @Test func nestedSwiftTestingSelectorsAreListed() async throws {
        let selected = ["NestedTests/Arithmetic/subtractsNumbers", "NestedTests/Inner/addsNumbers", "NestedTests/Inner/attaches", "NestedTests/Inner/fails", "NestedTests/Inner/flaky", "NestedTests/Inner/passes", "NestedTests/Outer"]
        let tests = try await Self.tests("nested", selected: selected)
        #expect(tests["selected"] as? String == "7 tests selected, each one in the result bundle", "\(tests)")
        #expect(tests["selectedNotInBundle"] == nil)
    }

    /// A parameterized test, `parameterised(value:)` in the bundle, selected by its function's name.
    @Test func aParameterizedSelectorIsListed() async throws {
        let selected = ["KitTests/ShapesTests/fails", "KitTests/ShapesTests/knownIssue", "KitTests/ShapesTests/parameterised", "KitTests/ShapesTests/passes", "KitTests/ShapesTests/skipped", "KitTests/ShapesTests/waits"]
        let tests = try await Self.tests("shapes", selected: selected)
        #expect(tests["selected"] as? String == "6 tests selected, each one in the result bundle", "\(tests)")
    }

    /// XCTest's methods, and a target selected whole.
    @Test func xctestSelectorsAreListed() async throws {
        let tests = try await Self.tests("configurations", selected: ["KitTests/ProbeTests/testFails", "KitTests/ProbeTests/testPasses", "KitTests"])
        #expect(tests["selected"] as? String == "3 tests selected, each one in the result bundle", "\(tests)")
    }

    /// A suite and a target selected whole, every test under them run, are each in the bundle.
    @Test func aSuiteSelectedWholeIsListed() async throws {
        let tests = try await Self.tests("nested", selected: ["NestedTests/Outer", "NestedTests/Arithmetic", "NestedTests"])
        #expect(tests["selected"] as? String == "3 tests selected, each one in the result bundle", "\(tests)")
    }

    /// A selected test the bundle doesn't list keeps its name, and a target the run never had too.
    @Test func aSelectedTestTheBundleDoesntListKeepsItsName() async throws {
        let tests = try await Self.tests("nested", selected: ["NestedTests/Inner/passes", "NestedTests/Inner/neverRan", "OtherTests/Inner/passes"])
        #expect(tests["selected"] as? String == "3 tests selected; the result bundle doesn't list the ones under selectedNotInBundle", "\(tests)")
        #expect(tests["selectedNotInBundle"] as? [String] == ["NestedTests/Inner/neverRan", "OtherTests/Inner/passes"])
    }

    /// Without the bundle's list, nothing says which are in it: the selection stays as it came.
    @Test func withoutTheBundlesListTheSelectionStays() async throws {
        let selected = ["NestedTests/Inner/passes", "NestedTests/Inner/neverRan"]
        let tests = try await Self.tests("nested", selected: selected, listed: false)
        #expect(tests["selected"] as? [String] == selected)
    }
}
