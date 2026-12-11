/// The compiler's excerpt of a diagnostic, the source lines it writes under the diagnostic and the caret line pointing at
/// the place: `12 | var appCount = 0` then `   |     |- error: …`, wherever a line of it turns up as an entry or a line
/// of its own (docs/findings.md, *An excerpt line listed as an error*).
enum CompilerExcerpt {
    /// Whether a line is one of an excerpt's: a line number and ` | `, or a bar, either padded.
    static func isLine(_ line: Substring) -> Bool {
        line.prefixMatch(of: #/\s*(?:\d+ \| |\|)/#) != nil
    }
}
