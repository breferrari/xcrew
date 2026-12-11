import Foundation

/// Which Xcode a run used, by its build: an Xcode updated in place keeps the app's path and changes its build.
enum RunXcode {
    static let developer = "/Contents/Developer"
    static let developerBytes = Array((".app" + developer).utf8)

    /// The app a log line's path into an Xcode's developer folder is in, as xcodebuild's `Command line invocation:`
    /// names itself, `xcrun` or not (docs/findings.md, *Which Xcode a run used*).
    static func app(in line: Substring) -> URL? {
        let bytes = line.utf8
        guard let end = CompilerDiagnostic.end(of: developerBytes, in: bytes) else { return nil }
        let before = bytes[..<bytes.index(end, offsetBy: -developer.utf8.count)]
        let start = before.indices.last { at in
            (before[at] == UInt8(ascii: " ") || before[at] == UInt8(ascii: "\"")) && before.index(after: at) < before.endIndex && before[before.index(after: at)] == UInt8(ascii: "/")
        }.map { before.index(after: $0) } ?? before.startIndex
        return URL(fileURLWithPath: String(Substring(before[start...])))
    }

    /// The build of the Xcode at `app`; nil when it has none to read.
    static func build(ofApp app: URL, files: any FileReading) -> String? {
        Xcodes.install(at: app, files: files).map(\.build).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The build of the Xcode a MobileBuildMCP run's log names in its head, the invocation that ends at the first blank
    /// line, read no further.
    static func build(ofLog log: URL, on machine: Machine) -> String? {
        let found = try? LogLines.first(in: log) { line -> URL?? in line.isEmpty ? .some(nil) : app(in: line).map { .some($0) } }
        guard let app = found ?? nil else { return nil }
        return build(ofApp: machine.onThisMachine(app), files: machine.files)
    }

    /// The build of the one Xcode open when an Xcode MCP run's result comes, the one that built it; nil with none open or
    /// several, when either may have.
    static func buildOfOpen(on machine: Machine) async -> String? {
        let open = Xcodes.running(in: await ProcessList.load(using: machine.runner), on: machine)
        guard open.count == 1, let only = open.first, !only.build.isEmpty else { return nil }
        return only.build
    }
}
