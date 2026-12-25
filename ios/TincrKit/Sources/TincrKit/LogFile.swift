import Foundation

/// A log that app and tunnel share, with UTC times to compare with those of
/// other computers. The older half is dropped when it gets too long.
public final class LogFile: @unchecked Sendable {
    public let url: URL
    private let maxBytes: Int
    private let lock = NSLock()

    public init(_ url: URL, maxBytes: Int = 1 << 20) {
        self.url = url
        self.maxBytes = maxBytes
    }

    public func append(_ line: String, at time: Date = Date()) {
        let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let entry = Data("\(time.formatted(style)) \(line)\n".utf8)
        lock.withLock {
            // Without a log the VPN still works.
            guard let file = try? FileHandle(forWritingTo: url) else {
                try? entry.write(to: url)
                return
            }
            defer { try? file.close() }
            if let size = try? file.seekToEnd(), size > maxBytes, let old = try? Data(contentsOf: url) {
                let half = old.suffix(maxBytes / 2)
                let whole = half.drop { $0 != UInt8(ascii: "\n") }.dropFirst()
                try? (whole + entry).write(to: url, options: .atomic)
            } else {
                try? file.write(contentsOf: entry)
            }
        }
    }

    public func read() -> String {
        (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
