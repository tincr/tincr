import Foundation

/// Requests for tincd's control connection, see `tincr.h`.
public enum ControlRequest {
    public static let nodes = "3"
    /// Checks the doorbell now.
    public static let keepalive = "18"

    /// The network has changed. Nil: there is none.
    public static func networkChanged(_ id: String?) -> String {
        ["10", id].compactMap { $0 }.joined(separator: " ")
    }
}

/// The number at the end of a reply.
public func controlResult(_ reply: String?) -> Int? {
    guard let fields = reply?.split(separator: "\n").last?.split(separator: " "), fields.count == 3 else { return nil }
    return Int(fields[2])
}

/// What the tunnel tells the app.
public struct DaemonStatus: Codable, Equatable {
    /// tincd is idle and wakes up with the first packet.
    public let asleep: Bool
    /// Names of the other devices that can be reached.
    public let online: [String]

    /// `nodes`: tincd's reply to `ControlRequest.nodes`.
    public init(asleep: Bool, nodes: String, own: String) {
        self.asleep = asleep
        online = nodes.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: " ")
            // Bit 4 of the status is "reachable".
            guard fields.count > 12, let status = Int(fields[12], radix: 16), status & 0x10 != 0 else { return nil }
            return String(fields[2])
        }.filter { $0 != own }.sorted()
    }
}

/// Whether tincd sleeps after this line of its log, nil if it does not say.
public func sleeps(after line: String) -> Bool? {
    if line.contains("Waking up: ") { return false }
    // Started asleep, it says so only by looking for a doorbell.
    let asleep = ["going to sleep", " to hold our doorbell", " holds our doorbell", "No doorbell"]
    return asleep.contains(where: line.contains) ? true : nil
}

/// When to check the doorbell. iOS wakes up every few seconds at times, and
/// tincd's own timer does not count the time asleep.
public struct CheckSchedule {
    private var next: ContinuousClock.Instant?

    public init() {
        next = .now
    }

    public func isDue(at now: ContinuousClock.Instant = .now) -> Bool {
        next.map { $0 <= now } ?? false
    }

    /// `answer`: seconds until tincd wants the next check, 0 if it plans none,
    /// negative if it never sleeps, nil if it did not answer.
    public mutating func checked(answer: Int?, at now: ContinuousClock.Instant = .now) {
        let seconds = answer ?? 0
        next = seconds < 0 ? nil : now + .seconds(max(seconds, 60))
    }
}
