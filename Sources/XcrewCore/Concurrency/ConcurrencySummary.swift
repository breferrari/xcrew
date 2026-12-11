import Foundation

/// A build's concurrency diagnostics in short, for the note after it: how many, and the note's words.
public struct ConcurrencySummary: Sendable, Equatable, Codable {
    public let count: Int
    public let note: String
    /// How many diagnostics are in each file, by its path: the mod gives the note again when a file has more than it
    /// has given, as new code adds one.
    public let files: [String: Int]
}
