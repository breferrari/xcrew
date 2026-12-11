import Foundation

/// The plugin directory's rule for a hooks module, as it words it when it refuses one: "Write each call on the capability
/// object as `$.noun.method(...)`, each registration as `on("event", hook)` on a line of its own". When it blocked the mod
/// at a `$` passed inside a closure (docs/findings.md, *How the plugin directory reads a plugin*), it said: "This file
/// uses $, the first parameter of a hook, in a way other than a plain call $.noun.method(...). Write the call plainly as
/// $.noun.method(...), with nothing wrapped around its parts: no parentheses, cast, "!", "?." or square brackets. [...]
/// the directory reads that name as $ everywhere in a file that declares a hook." So `$` stands only as a hook's first
/// parameter and in plain `$.noun.method(...)` calls with nothing chained on what they return; it goes to no function,
/// and the API goes under no other name. Claude Code's docs (*Check what Claude Code reads from your mod*) are narrower:
/// they allow `$` passed to a top-level function of the file and to `$.state`'s `read` and `update`. This is the
/// portal's reading, the stricter, on purpose: only a scan tells which the portal applies, one use per scan. It reads a
/// module's source with its comments, strings and regular expressions blanked, so only code is read, and lists each use
/// that breaks it.
struct DirectoryRule {
    /// A use the rule refuses: its line, counted from 1, and the line's code.
    struct Breach: Equatable, CustomStringConvertible {
        let line: Int
        let code: String
        var description: String { "\(line): \(code)" }
    }

    /// The plugin's own properties, which the API declares as values, not methods: `CoreEngineInterface.plugin` in the
    /// API types (`.claude-plugin/types/claude-code/index.d.ts`), "This plugin, as loaded: its manifest name and its
    /// directory". A plugin can read its own directory no other way, so the rule's "each call" doesn't reach them.
    static let pluginProperties: Set = ["name", "root"]

    /// How far around a use the checks here look.
    static let reach = 200

    /// Each use of `$` or `on` in `source` that the rule refuses, and each parameter that takes the API under another name.
    /// The helpers named in `helpers` still take `$` while the mod moves off that shape: each takes it as a parameter,
    /// and `$` may go whole to one with nothing chained on what it returns, as the directory read the mod before it
    /// named a `$` passed inside a closure. Passed inside a closure, the shape it named, it's still let through until
    /// the helper moves: the allowance is the gap, and it closes when the list is empty.
    static func breaches(in written: String, allowing helpers: Set<String> = []) -> [Breach] {
        let source = written.replacingOccurrences(of: "\r\n", with: "\n")
        let text = blanked(source)
        let code = Array(text)
        let lines = source.components(separatedBy: "\n")
        let hooks = hookParameters(in: text)
        let allowedSpans = helperBodies(named: helpers, in: text)
        let refused = occurrences(of: "$", in: code).filter { index in
            let isHelpersOwn = allowedSpans.contains { $0.contains(index) } && isParameter(at: index, name: "$", code: code)
            return !hooks.contains(index) && !isHelpersOwn && !isPassed(at: index, toOneOf: helpers, in: code) && !isPlainCall(at: index, in: code)
        } + occurrences(of: "on", in: code).filter { !isAllowedOn(at: $0, in: code) } + misnamedAPI(in: text)
        return Set(refused.map { index in code[..<index].filter { $0 == "\n" }.count + 1 }).sorted()
            .map { Breach(line: $0, code: lines[$0 - 1].trimmingCharacters(in: .whitespaces)) }
    }

    /// Whether `$` at `index` is a plain `$.noun.method(...)` call, with nothing chained on what it returns, or a read of
    /// one of the plugin's own properties.
    static func isPlainCall(at index: Int, in code: [Character]) -> Bool {
        let after = window(code, after: index + 1)
        if let call = after.firstMatch(of: /^\.[A-Za-z_]\w*\.[A-Za-z_]\w*\s*(?:<[^()]*>)?\(/) {
            let open = index + call.output.count
            guard let close = enclosingCallClose(after: open + 1, in: code) else { return false }
            return !isChained(after: close, in: code)
        }
        if let property = after.firstMatch(of: /^\.plugin\.(\w+)\b(?!\s*[(\[.])/), pluginProperties.contains(String(property.1)) { return true }
        return false
    }

    /// Whether `on` at `index` is one the rule reads: the register function's parameter, a registration on its own line,
    /// or a property key named `on`.
    static func isAllowedOn(at index: Int, in code: [Character]) -> Bool {
        if isParameter(at: index, name: "on", code: code) { return true }
        let before = window(code, before: index), after = window(code, after: index + 2)
        if after.firstMatch(of: /^\s*\(/) != nil { return before.firstMatch(of: /(?:^|\n)[ \t]*$/) != nil }
        return after.firstMatch(of: /^\s*:/) != nil && before.firstMatch(of: /[{,]\s*$/) != nil
    }

    /// Whether `$` at `index` is one whole argument to a call of one of `helpers`, with nothing chained on what it returns.
    static func isPassed(at index: Int, toOneOf helpers: Set<String>, in code: [Character]) -> Bool {
        guard !helpers.isEmpty, window(code, before: index).firstMatch(of: /[(,]\s*$/) != nil, window(code, after: index + 1).firstMatch(of: /^\s*[,)]/) != nil,
              let open = enclosingCallOpen(before: index, in: code),
              let close = enclosingCallClose(after: index, in: code),
              let callee = window(code, before: open).firstMatch(of: /(?:^|[^.\w$])([A-Za-z_$][\w$]*)\s*$/) else { return false }
        return helpers.contains(String(callee.1)) && !isChained(after: close, in: code)
    }

    /// The span of each top-level function named in `names`, from its declaration to its body's closing brace.
    static func helperBodies(named names: Set<String>, in text: String) -> [Range<Int>] {
        guard !names.isEmpty else { return [] }
        let code = Array(text)
        return text.matches(of: /(?m)^(?:export\s+)?(?:async\s+)?function\*?\s+([A-Za-z_]\w*)\s*\(/).compactMap { match in
            guard names.contains(String(match.1)) else { return nil }
            let start = text.distance(from: text.startIndex, to: match.range.lowerBound)
            let open = text.distance(from: text.startIndex, to: match.range.upperBound) - 1
            guard let close = enclosingCallClose(after: open + 1, in: code), let body = bodyOpen(after: close, in: code),
                  let end = closingBrace(of: body, in: code) else { return nil }
            return start..<(end + 1)
        }
    }

    /// The `{` that opens a function's body after its parameter list closes at `close`: past a return type, whose own
    /// braces sit inside `<…>` or follow a `:`, `|`, `&` or `,`.
    static func bodyOpen(after close: Int, in code: [Character]) -> Int? {
        var angles = 0, braces = 0, previous: Character = ")"
        for position in (close + 1)..<code.count {
            let character = code[position]
            switch character {
            case "<": angles += 1
            case ">" where position > 0 && code[position - 1] != "=": angles -= 1
            case "{" where angles == 0 && braces == 0 && !":|&,".contains(previous): return position
            case "{": braces += 1
            case "}": braces -= 1
            default: break
            }
            if !character.isWhitespace { previous = character }
        }
        return nil
    }

    /// The `}` that closes the `{` at `open`.
    static func closingBrace(of open: Int, in code: [Character]) -> Int? {
        var depth = 0
        for position in open..<code.count {
            if code[position] == "{" { depth += 1 }
            if code[position] == "}" {
                depth -= 1
                if depth == 0 { return position }
            }
        }
        return nil
    }

    /// Where each registration's hook, and the `.catch` handler chained on it, takes `$` as its first parameter.
    static func hookParameters(in text: String) -> Set<Int> {
        let code = Array(text)
        return Set(handlers(in: text).compactMap { handler in
            guard let first = firstParameter(of: handler, in: code), first.name == "$" else { return nil }
            return first.at
        })
    }

    /// The first parameter of the hook or handler that starts at `handler`, and where its name stands: empty when it's
    /// destructured.
    static func firstParameter(of handler: Int, in code: [Character]) -> (name: String, at: Int)? {
        let start = String(code[handler..<min(handler + reach, code.count)])
        guard let first = start.firstMatch(of: /^\s*(?:async\s+)?(?:function\s*\*?\s*[\w$]*\s*)?(?:\(\s*([^\s,):]*)|([A-Za-z_$][\w$]*)\s*=>)/),
              let name = first.1 ?? first.2 else { return nil }
        return (String(name), handler + start.distance(from: start.startIndex, to: name.startIndex))
    }

    /// Where each registration's hook starts, and the `.catch` handler chained on it; a registration whose end can't be
    /// found is at its `(`.
    static func handlers(in text: String) -> [Int] {
        let code = Array(text)
        return text.matches(of: /(?m)^[ \t]*on\(/).flatMap { registration -> [Int] in
            let open = text.distance(from: text.startIndex, to: registration.range.upperBound) - 1
            guard let close = enclosingCallClose(after: open + 1, in: code) else { return [open] }
            // The hook is the last argument; a `.catch` on the registration takes a handler of the same shape.
            var found = [lastArgument(of: open, to: close, in: code)]
            if let caught = window(code, after: close + 1).firstMatch(of: /^\s*\.catch\(/) {
                let catchOpen = close + 1 + caught.output.count - 1
                if let catchClose = enclosingCallClose(after: catchOpen + 1, in: code) { found.append(lastArgument(of: catchOpen, to: catchClose, in: code)) }
            }
            return found
        }
    }

    /// Where a hook or a function takes the mods API under a name other than `$`: a parameter typed `EngineInterface`
    /// (a type of one of its parts, `EngineInterface['clock']['now']`, is a part's, not the API's; an array of it isn't),
    /// or the first parameter of a registration's hook, or of the `.catch` handler chained on it, that's another name
    /// or destructured; and a registration whose end can't be found.
    static func misnamedAPI(in text: String) -> [Int] {
        let code = Array(text)
        let typed = text.matches(of: /([A-Za-z_$][\w$]*|\})\s*\??\s*:\s*(?:Core)?EngineInterface\b(?!\s*\[\s*[^\]\s])/).filter { $0.1 != "$" }
            .map { text.distance(from: text.startIndex, to: $0.range.lowerBound) }
        let misnamed = handlers(in: text).filter { handler in
            if code[handler] == "(" && window(code, before: handler).hasSuffix("on") { return true }
            guard let name = firstParameter(of: handler, in: code)?.name else { return false }
            return !name.isEmpty && name != "$"
        }
        return typed + misnamed
    }

    /// Where the last argument of the call whose brackets run from `open` to `close` starts, past a trailing comma.
    static func lastArgument(of open: Int, to close: Int, in code: [Character]) -> Int {
        var depth = 0, starts = [open + 1]
        for position in (open + 1)..<close {
            switch code[position] {
            case "(", "[", "{": depth += 1
            case ")", "]", "}": depth -= 1
            case "," where depth == 0: starts.append(position + 1)
            default: continue
            }
        }
        let last = starts[starts.count - 1]
        return code[last..<close].allSatisfy(\.isWhitespace) && starts.count > 1 ? starts[starts.count - 2] : last
    }

    /// Where `name` stands as a whole identifier in `code`, not part of a longer one or a property after a `.`.
    static func occurrences(of name: String, in code: [Character]) -> [Int] {
        let word = Array(name)
        return code.indices.filter { index in
            guard code[index...].starts(with: word) else { return false }
            if index > 0, isIdentifier(code[index - 1]) || code[index - 1] == "." { return false }
            return index + word.count == code.count || !isIdentifier(code[index + word.count])
        }
    }

    static func isIdentifier(_ character: Character) -> Bool { character.isLetter || character.isNumber || character == "_" || character == "$" }

    /// Whether anything is chained on the call that ends at `close`: a member, an index, a call or a tag, read past a
    /// `!` and past parentheses that only group it, as `(await f($)).x`.
    static func isChained(after close: Int, in code: [Character]) -> Bool {
        var position = close + 1
        while position < code.count {
            let next = window(code, after: position)
            if next.firstMatch(of: /^\s*(?:\??\.|\[|\(|`)/) != nil { return true }
            guard let skipped = next.firstMatch(of: /^\s*(!|\))/) else {
                // Inside parentheses that only group it, as `(f($) || x).y`, the chain is read after them.
                guard let group = enclosingCallClose(after: position, in: code), let open = matchingOpen(of: group, in: code), !isCall(opening: open, in: code) else { return false }
                position = group + 1
                continue
            }
            position += skipped.output.0.count
            // A parenthesis that closes another call's arguments ends the chain the call could be part of.
            if skipped.output.1 == ")", let open = matchingOpen(of: position - 1, in: code), isCall(opening: open, in: code) { return false }
        }
        return false
    }

    /// Whether the `(` at `open` starts a call's arguments: it follows a name, other than a keyword as `await`, or a
    /// call's or an index's close.
    static func isCall(opening open: Int, in code: [Character]) -> Bool {
        let before = window(code, before: open)
        return before.firstMatch(of: /(?:[\w$)\]>]|\?\.)\s*$/) != nil
            && before.firstMatch(of: /(?:^|[^\w$])(?:void|await|return|typeof|in|of|case|new|delete|yield|throw|else|do|async)\s*$/) == nil
    }

    /// The `(` that `close`, a `)`, closes.
    static func matchingOpen(of close: Int, in code: [Character]) -> Int? {
        enclosingCallOpen(before: close, in: code)
    }

    /// Whether `name` at `index` is a parameter: the one of an arrow, `$ =>`, or one in the list an arrow or a function
    /// declares.
    static func isParameter(at index: Int, name: String, code: [Character]) -> Bool {
        let after = window(code, after: index + name.count), before = window(code, before: index)
        if after.firstMatch(of: /^\s*=>/) != nil { return true }
        guard before.firstMatch(of: /[(,]\s*$/) != nil, after.firstMatch(of: /^\s*[:,)]/) != nil,
              let open = enclosingCallOpen(before: index, in: code), let close = enclosingCallClose(after: index, in: code) else { return false }
        let opener = window(code, before: open)
        if opener.firstMatch(of: /function\s*\*?\s*[\w$]*\s*$/) != nil { return true }
        // A list after a name is a call's arguments, unless the name is `async`, an arrow's.
        if opener.firstMatch(of: /[\w$)\]]\s*$/) != nil, opener.firstMatch(of: /(?:^|[^\w$])async\s*$/) == nil { return false }
        return window(code, after: close + 1).firstMatch(of: /^\s*(?::[^;{}()\n?]*)?=>/) != nil
    }

    /// The code just before `index`, or just after it, as far as `reach`.
    static func window(_ code: [Character], before index: Int) -> String { String(code[max(index - reach, 0)..<index]) }
    static func window(_ code: [Character], after index: Int) -> String { String(code[min(index, code.count)..<min(index + reach, code.count)]) }

    /// The `(` that opens the brackets around `index`; nil when they're `[` or `{`.
    static func enclosingCallOpen(before index: Int, in code: [Character]) -> Int? {
        var depth = 0
        for position in stride(from: index - 1, through: 0, by: -1) {
            switch code[position] {
            case ")", "]", "}": depth += 1
            case "(", "[", "{":
                if depth == 0 { return code[position] == "(" ? position : nil }
                depth -= 1
            default: continue
            }
        }
        return nil
    }

    /// The `)` that closes the brackets around `index`; nil when they're `]` or `}`.
    static func enclosingCallClose(after index: Int, in code: [Character]) -> Int? {
        var depth = 0
        for position in index..<code.count {
            switch code[position] {
            case "(", "[", "{": depth += 1
            case ")", "]", "}":
                if depth == 0 { return code[position] == ")" ? position : nil }
                depth -= 1
            default: continue
            }
        }
        return nil
    }

    /// `source` with each comment, string, template text and regular expression's characters spaced out, its lines kept,
    /// and the code inside a template's `${…}` kept.
    static func blanked(_ source: String) -> String {
        let characters = Array(source)
        var out: [Character] = []
        var index = 0
        // For each template open, `nil` while in its text, else how many braces deep its `${…}` code is.
        var templates: [Int?] = []
        var previous: Character = "\n"
        func blank(_ range: Range<Int>) { out += characters[range].map { $0 == "\n" ? "\n" : " " } }
        func startsRegularExpression() -> Bool {
            if "(,=:[!&|?{};+-*%<>~^\n".contains(previous) { return true }
            return String(out.suffix(12)).firstMatch(of: /(?:^|[^\w$])(?:return|typeof|case|of|in)\s*$/) != nil
        }
        // A string or regular expression from `index`, closed by `closer` on its line: blanked between, and the newline
        // that ends an unclosed one kept.
        func literal(closedBy closer: Character, readsClasses: Bool) {
            var end = index + 1, inClass = false
            while end < characters.count, characters[end] != "\n" {
                if characters[end] == "\\" { end += 2; continue }
                if readsClasses, characters[end] == "[" {
                    inClass = true
                } else if readsClasses, characters[end] == "]" {
                    inClass = false
                } else if characters[end] == closer, !inClass {
                    break
                }
                end += 1
            }
            end = min(end, characters.count)
            out.append(characters[index]); blank((index + 1)..<end)
            if end < characters.count, characters[end] == closer { out.append(closer); end += 1 }
            previous = closer; index = end
        }
        while index < characters.count {
            let character = characters[index]
            if let open = templates.last, open == nil {
                if character == "\\" { blank(index..<min(index + 2, characters.count)); index += 2; continue }
                if character == "`" { templates.removeLast(); out.append(character); previous = character; index += 1; continue }
                if character == "$", index + 1 < characters.count, characters[index + 1] == "{" {
                    templates[templates.count - 1] = 0
                    out += [" ", "{"]; previous = "{"; index += 2; continue
                }
                blank(index..<(index + 1)); index += 1; continue
            }
            let rest = characters[index...]
            if rest.starts(with: "//") {
                let end = characters[index...].firstIndex(of: "\n") ?? characters.count
                blank(index..<end); index = end; continue
            }
            if rest.starts(with: "/*") {
                var end = index + 2
                while end + 1 < characters.count, !(characters[end] == "*" && characters[end + 1] == "/") { end += 1 }
                end = min(end + 2, characters.count)
                blank(index..<end); index = end; continue
            }
            if character == "'" || character == "\"" { literal(closedBy: character, readsClasses: false); continue }
            if character == "`" { templates.append(nil); out.append(character); index += 1; continue }
            if character == "/", startsRegularExpression() { literal(closedBy: "/", readsClasses: true); continue }
            if let depth = templates.last, let depth {
                if character == "{" { templates[templates.count - 1] = depth + 1 }
                if character == "}" {
                    if depth == 0 { templates[templates.count - 1] = nil; out.append("}"); previous = "}"; index += 1; continue }
                    templates[templates.count - 1] = depth - 1
                }
            }
            out.append(character)
            if !character.isWhitespace || character == "\n" { previous = character }
            index += 1
        }
        return String(out)
    }
}
