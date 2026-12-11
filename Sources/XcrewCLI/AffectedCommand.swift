import Foundation
import XcrewCore

/// The tests a change can break, as JSON, for the mod's `affected` tool: the base it compared against, the files that
/// changed, and either the test targets to select or why everything must run. The change is everything since the merge
/// base with the remote's default branch, uncommitted and untracked files included; with no remote, the working tree.
struct AffectedCommand: Command {
    let name = "affected"
    let valuedOptions: Set<String> = ["base"]
    let usage = ["affected [--base <ref>]   the tests a change can break, as JSON: since the merge base with <ref>, or with the remote's default branch"]

    struct Answer: Codable, Equatable {
        /// The base compared with, in words; none when git couldn't say what changed.
        let base: String?
        let changed: [String]
        let selections: [String]?
        let runAll: String?
        /// How many test targets the project declares, the suite the selections are part of; absent when everything runs.
        var suite: Int?
        /// The shared schemes that test only targets in `selections`; absent when there are none or `whole` is named.
        var schemes: [TestSchemes.Scheme]?
        /// The scheme that tests every selected target, when they're most of the suite.
        var whole: AffectedTests.Reach?
        /// The scheme that tests each selected target no scheme in `schemes` tests, with the fewest more.
        var nearest: [AffectedTests.Reach]?
        /// The selections that are UI test bundles; absent when none is.
        var uiSelections: [String]?
    }

    func run(_ invocation: Invocation) async throws -> Int32 {
        let project = invocation.context.project
        let answer: Answer
        switch await GitChanges.since(invocation.arguments["base"], in: project, using: invocation.context.machine.runner) {
        case let .failure(failure):
            answer = Answer(base: nil, changed: [], selections: nil, runAll: failure.description)
        case let .success(change):
            let affected = AffectedTests.of(changed: change.files, in: project)
            let root = project.canonicalRoot + "/"
            answer = Answer(base: change.base, changed: change.files.map { $0.hasPrefix(root) ? String($0.dropFirst(root.count)) : $0 }, selections: affected.selections, runAll: affected.runAll, suite: affected.suite, schemes: affected.schemes, whole: affected.whole, nearest: affected.nearest, uiSelections: affected.uiSelections)
        }
        invocation.print(String(decoding: try JSONEncoder.sorted.encode(answer), as: UTF8.self))
        return 0
    }
}
