import Foundation
import Testing
import XcrewCore

/// Every warning the line above the prompt shows asks for an action, so it stays there until a doctor read finds it
/// fixed (docs/findings.md, *How long a doctor's warning stays*). A warning names its fix in the house form, what was
/// found, then `: ` and the fix; one that names none is a choice the person may have made, kept off the band with
/// `.offThePrompt()` and shown only by the full `/xcrew doctor`.
@Suite struct BandWarningTests {
    /// Each `.warn(` in a check's source that isn't kept off the band, with the text of the strings it can show.
    static func bandWarnings(in source: String) -> [String] {
        let text = Array(source)
        var found: [String] = []
        var index = 0
        let opener = Array(".warn(")
        while index + opener.count <= text.count {
            guard Array(text[index..<index + opener.count]) == opener else { index += 1; continue }
            let start = index + opener.count
            let end = Self.closingParenthesis(in: text, from: start)
            let rest = String(text[min(end + 1, text.count)...].prefix(16))
            if !rest.hasPrefix(".offThePrompt()") {
                var shown = Self.literals(in: Array(text[start..<end]))
                for helper in String(text[start..<end]).matches(of: /Self\.(\w+)\(/) {
                    shown += Self.literals(in: Array(Self.body(of: String(helper.output.1), in: source)))
                }
                found.append(shown)
            }
            index = end + 1
        }
        return found
    }

    /// Where the parenthesis opened before `start` closes, past strings and their interpolations.
    static func closingParenthesis(in text: [Character], from start: Int) -> Int {
        var depth = 1
        var index = start
        var inString = false
        var interpolation = 0
        while index < text.count {
            let character = text[index]
            if inString {
                if character == "\\", index + 1 < text.count, text[index + 1] == "(" { interpolation += 1; inString = false; index += 2; continue }
                if character == "\\" { index += 2; continue }
                if character == "\"" { inString = false }
            } else if character == "\"" {
                inString = true
            } else if character == "(" {
                depth += 1
            } else if character == ")" {
                if interpolation > 0, depth == 1 { interpolation -= 1; inString = true } else {
                    depth -= 1
                    if depth == 0 { return index }
                }
            }
            index += 1
        }
        return text.count
    }

    /// The characters inside string literals, interpolations included as written.
    static func literals(in text: [Character]) -> String {
        var shown = ""
        var inString = false
        var index = 0
        while index < text.count {
            let character = text[index]
            if character == "\"" { inString.toggle() } else if inString {
                if character == "\\", index + 1 < text.count { shown.append(character); shown.append(text[index + 1]); index += 2; continue }
                shown.append(character)
            }
            index += 1
        }
        return shown
    }

    /// The source of `static func name` in `source`, up to the next declaration.
    static func body(of name: String, in source: String) -> Substring {
        guard let start = source.range(of: "static func \(name)(") else { return "" }
        let rest = source[start.upperBound...]
        return rest[..<(rest.range(of: "\n    }")?.upperBound ?? rest.endIndex)]
    }

    @Test func everyWarningOnTheBandNamesItsFix() throws {
        for check in Doctor.checks {
            let name = String(describing: type(of: check))
            let file = ManifestTests.repository.appending(path: "Sources/XcrewCore/Doctor/Checks/\(name).swift")
            let source = try String(contentsOf: file, encoding: .utf8)
            for shown in Self.bandWarnings(in: source) {
                #expect(shown.contains(": "), "\(name): a warning on the band names no fix: \(shown)")
            }
        }
    }

    /// The reader finds a warning kept off the band, one that names no fix, and one behind a helper.
    @Test func theReaderSeesWhatTheBandShows() {
        let source = #"""
        struct Sample {
            func run() -> CheckResult {
                if a { return .warn("found \(thing.name(of: "x")): fix it").offThePrompt() }
                if b { return .warn("found (\(count)) things; nothing to do") }
                return .warn(Self.message(old))
            }
            static func message(_ old: String) -> String {
                "old at \(old): remove it"
            }
        }
        """#
        let shown = Self.bandWarnings(in: source)
        #expect(shown.count == 2)
        #expect(shown.first?.contains(": ") == false)
        #expect(shown.last?.contains("remove it") == true)
    }
}
