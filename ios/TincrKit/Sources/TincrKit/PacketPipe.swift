#if canImport(Darwin)
import Foundation

/// Carries raw IP packets between iOS and tincd, which wants a file descriptor.
public final class PacketPipe {
    /// tincd's end, which tincd closes.
    public let daemonEnd: Int32
    private let end: Int32
    private var source: DispatchSourceRead?

    public init() throws {
        var ends: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_DGRAM, 0, &ends) == 0 else { throw Self.error() }
        (end, daemonEnd) = (ends[0], ends[1])
        // The default holds two packets.
        var size: Int32 = 512 * 1024
        for end in ends {
            for option in [SO_SNDBUF, SO_RCVBUF] {
                setsockopt(end, SOL_SOCKET, option, &size, socklen_t(MemoryLayout.size(ofValue: size)))
            }
        }
        // tincd may be gone.
        var on: Int32 = 1
        setsockopt(end, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout.size(ofValue: on)))
        guard fcntl(end, F_SETFL, O_NONBLOCK) == 0 else { throw Self.error() }
    }

    /// Drops what does not fit, like any network.
    public func send(_ packets: [Data]) {
        for packet in packets {
            _ = packet.withUnsafeBytes { Darwin.send(end, $0.baseAddress, $0.count, 0) }
        }
    }

    /// Calls `deliver` on `queue` with packets from tincd until `close()`.
    public func receive(on queue: DispatchQueue, deliver: @escaping ([Data]) -> Void) {
        let end = end
        let source = DispatchSource.makeReadSource(fileDescriptor: end, queue: queue)
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        source.setEventHandler {
            var packets: [Data] = []
            while packets.count < 64 {
                let size = recv(end, &buffer, buffer.count, 0)
                guard size > 0 else { break }
                packets.append(Data(buffer[..<size]))
            }
            if !packets.isEmpty { deliver(packets) }
        }
        source.setCancelHandler { Darwin.close(end) }
        source.resume()
        self.source = source
    }

    /// Ends `receive`.
    public func close() {
        source?.cancel()
        source = nil
    }

    private static func error() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
#endif
