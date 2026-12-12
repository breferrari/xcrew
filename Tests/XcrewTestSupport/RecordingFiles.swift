import Foundation
import Synchronization
import XcrewCore

/// Files read through the ones it wraps, keeping each file whose bytes were read, in order: what a test counts of what
/// xcrew opens. A look at a folder, a file's time or whether it's there isn't kept.
public final class RecordingFiles: FileReading {
    public let wrapped: any FileReading
    private let opened = Mutex<[String]>([])

    public init(_ wrapped: any FileReading) { self.wrapped = wrapped }

    /// Every file whose bytes were read so far, by path.
    public var read: [String] { opened.withLock { $0 } }

    public func data(at url: URL) -> Data? {
        opened.withLock { $0.append(url.path) }
        return wrapped.data(at: url)
    }

    public func names(in folder: URL) -> [String]? { wrapped.names(in: folder) }
    public func exists(_ url: URL) -> Bool { wrapped.exists(url) }
    public func isMissing(_ url: URL) -> Bool { wrapped.isMissing(url) }
    public func modified(_ url: URL) -> Date? { wrapped.modified(url) }
    public func resolved(_ url: URL) -> URL { wrapped.resolved(url) }
    public func mountedVolumes() -> Set<String> { wrapped.mountedVolumes() }
    public func admit(_ machine: Machine) { wrapped.admit(machine) }
}
