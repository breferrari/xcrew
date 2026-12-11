import Foundation
import Testing
import XcrewCore

/// Every warning the line above the prompt shows asks for an action, so it stays there until a doctor read finds it
/// fixed (docs/findings.md, *How long a doctor's warning stays*). A warning names its fix in the house form, what was
/// found, then `: ` and the fix; one that names none is a choice the person may have made, kept off the band with
/// `.offThePrompt()` and shown only by the full `/xcrew doctor`.
@Suite struct BandWarningTests {
    /// The text each `.warn(` in a check's source can show on the band, outside its interpolations; nil for one it can't
    /// read, so a form the reader doesn't know fails the test rather than passing unread.
    static func bandWarningTexts(in source: String) -> [String?] {
        let text = Array(source)
        let opener = Array(".warn(")
        var found: [String?] = []
        var index = 0
        while index + opener.count <= text.count {
            guard Array(text[index..<index + opener.count]) == opener else { index += 1; continue }
            let start = index + opener.count
            let end = closingParenthesis(in: text, from: start)
            let after = String(text[min(end + 1, text.count)...].prefix(64)).drop { $0.isWhitespace }
            if !after.hasPrefix(".offThePrompt()") {
                let argument = Array(text[start..<end])
                var shown = literals(in: argument)
                for helper in String(argument).matches(of: /Self\.(\w+)\(/) {
                    shown = shown.flatMap { text in literals(in: Array(body(of: String(helper.output.1), in: source))).map { text + $0 } }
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
        while index < text.count {
            switch text[index] {
            case "\"": index = closingQuote(in: text, from: index + 1)
            case "(": depth += 1
            case ")":
                depth -= 1
                if depth == 0 { return index }
            default: break
            }
            index += 1
        }
        return text.count
    }

    /// Where the string opened before `start` closes, past its escapes and interpolations.
    static func closingQuote(in text: [Character], from start: Int) -> Int {
        var index = start
        while index < text.count, text[index] != "\"" {
            if text[index] == "\\", index + 1 < text.count, text[index + 1] == "(" {
                index = closingParenthesis(in: text, from: index + 2) + 1
            } else {
                index += text[index] == "\\" ? 2 : 1
            }
        }
        return index
    }

    /// The text of the string literals in `text`, each interpolation as `…`; nil when it holds a raw or multi-line
    /// string, which this reader doesn't parse.
    static func literals(in text: [Character]) -> String? {
        var shown = ""
        var index = 0
        while index < text.count {
            if text[index] == "#", index + 1 < text.count, text[index + 1] == "\"" { return nil }
            guard text[index] == "\"" else { index += 1; continue }
            if index + 2 < text.count, text[index + 1] == "\"", text[index + 2] == "\"" { return nil }
            index += 1
            while index < text.count, text[index] != "\"" {
                if text[index] == "\\", index + 1 < text.count, text[index + 1] == "(" {
                    index = closingParenthesis(in: text, from: index + 2) + 1
                    shown += "…"
                } else if text[index] == "\\" {
                    index += 2
                } else {
                    shown.append(text[index])
                    index += 1
                }
            }
            index += 1
        }
        return shown
    }

    /// The source of `static func name` in `source`, up to the end of its body.
    static func body(of name: String, in source: String) -> Substring {
        guard let start = source.range(of: "static func \(name)(") else { return "" }
        let rest = source[start.upperBound...]
        return rest[..<(rest.range(of: "\n    }")?.upperBound ?? rest.endIndex)]
    }

    /// Whether `text` ends in a fix: something after its last `: `.
    static func namesItsFix(_ text: String) -> Bool {
        guard let colon = text.range(of: ": ", options: .backwards) else { return false }
        return !text[colon.upperBound...].trimmingCharacters(in: .whitespaces).isEmpty
    }

    static func checkSources() throws -> [(name: String, text: String)] {
        try Doctor.checks.map { check in
            let name = String(describing: type(of: check))
            let file = ManifestTests.repository.appending(path: "Sources/XcrewCore/Doctor/Checks/\(name).swift")
            return (name, try String(contentsOf: file, encoding: .utf8))
        }
    }

    @Test func everyWarningOnTheBandNamesItsFix() throws {
        var read = 0
        for (name, source) in try Self.checkSources() {
            for shown in Self.bandWarningTexts(in: source) {
                guard let shown else {
                    Issue.record("\(name): a warning on the band is built in a form this test can't read")
                    continue
                }
                read += 1
                #expect(Self.namesItsFix(shown), "\(name): a warning on the band names no fix: \(shown)")
            }
        }
        #expect(read > 0)
    }

    /// `.warn(` is the one way a check makes a warning, so the reader above sees them all.
    @Test func everyWarningIsMadeWithWarn() throws {
        for (name, source) in try Self.checkSources() {
            #expect(!source.contains("status: .warn"), "\(name) makes a warning without `.warn(`")
        }
    }

    /// The reader skips one kept off the band, wherever its `.offThePrompt()` starts, reads interpolations as `…`,
    /// follows a helper, and refuses the strings it doesn't parse.
    @Test func theReaderSeesWhatTheBandShows() {
        let source = #"""
        struct Sample {
            func run() -> CheckResult {
                if a { return .warn("found \(thing.name(of: "x")): fix it").offThePrompt() }
                if b { return .warn("found \(list.joined(separator: ", ")) things")
                    .offThePrompt() }
                if c { return .warn("found \(thing.name(of: "x")) things; nothing to do") }
                if d { return .warn(#"raw "quoted": fix"#) }
                return .warn(Self.message(old))
            }
            static func message(_ old: String) -> String {
                "old at \(old): remove it"
            }
        }
        """#
        let shown = Self.bandWarningTexts(in: source)
        #expect(shown == ["found … things; nothing to do", nil, "old at …: remove it"])
        #expect(shown.compactMap { $0 }.map(Self.namesItsFix) == [false, true])
    }
}
