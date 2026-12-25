import Foundation
import Testing

@testable import TincrKit

private let slug = String(repeating: "A", count: 48)

@Test(arguments: [
    ("tinc://join/h:1/\(slug)", "h:1/\(slug)"),
    (" h/\(slug)\n", "h/\(slug)"),
    ("tinc:[::1]:655/\(slug)", "[::1]:655/\(slug)"),
    ("Hi! Join us:\ntinc://join/vpn.example.org/\(slug). See you", "vpn.example.org/\(slug)"),
    ("(müller.example:1/\(slug))", "müller.example:1/\(slug)"),
    ("h/short", nil),
    ("h/\(slug)A", nil),
    ("https://example.com/", nil),
])
func findsTheInvitation(text: String, url: String?) {
    #expect(invitationURL(in: text) == url)
}

@Test func readsAnInvitation() throws {
    let config = try NetworkConfig(invitation: """
        Name = phone
        NetName = mesh
        ConnectTo = gate
        Ifconfig 10.243.42.42/16
        Ifconfig = 42:0:da2d::1/16
        Route = 10.6.5.5/12
        Route = 42::/16
        DNSAddress = 10.243.0.53
        DNSAddress = 42::53
        DNSSuffix = r.
        #-------------------------------------#
        Name = gate
        Address = 192.0.2.1 655
        Subnet = 10.243.0.1
        """)
    #expect(config.name == "phone")
    #expect(config.network == "mesh")
    #expect(config.addresses.map(\.description) == ["10.243.42.42/16", "42:0:da2d::1/16"])
    #expect(config.addresses.map(\.mask.description) == ["255.255.0.0", "ffff::"])
    #expect(config.routes.map(\.description) == ["10.0.0.0/12", "42::/16"])
    #expect(config.daemonOptions == "Port=0\nDNSAddress=42::53\nDNSAddress=10.243.0.53\nDNSSuffix=r")
}

@Test func leavesOutWhatIOSCannotUse() throws {
    let config = try NetworkConfig(invitation: """
        Name = phone
        Ifconfig = 10.5.0.2/33
        Ifconfig = 0.0.0.0/24
        Ifconfig = gate.example/24
        Ifconfig = 10.5.0.2/24
        Route = 127.0.0.1/8
        Route = 10.7.0.0/-1
        Route = 10.8.0.999/24
        """)
    #expect(config.addresses.map(\.description) == ["10.5.0.2/24"])
    #expect(config.routes.isEmpty)
}

@Test(arguments: [
    "DNSAddress = 10.5.0.53",
    "DNSSuffix = r",
    // No IPv6 here, not an address, its own, or never in a tunnel.
    "DNSAddress = 42::53\nDNSSuffix = r",
    "DNSAddress = gate\nDNSSuffix = r",
    "DNSAddress = 10.5.0.2\nDNSSuffix = r",
    "DNSAddress = 127.0.0.53\nDNSSuffix = r",
    "DNSAddress = 169.254.0.53\nDNSSuffix = r",
    "DNSAddress = 10.5.0.53\nDNSSuffix = a..b",
    "Name = gate\nDNSAddress = 10.5.0.53\nDNSSuffix = r",
])
func dnsThatCannotWorkStaysOff(lines: String) throws {
    let config = try NetworkConfig(invitation: "Name = phone\nIfconfig = 10.5.0.2/24\n" + lines)
    #expect(config.daemonOptions == "Port=0")
}

@Test func refusesInvitationsThatCannotWork() {
    #expect(throws: InvitationError.noAddress) { try NetworkConfig(invitation: "Name = phone") }
    #expect(throws: InvitationError.peerInsideRoute(peer: "10.243.0.1", route: "10.243.0.0/16")) {
        try NetworkConfig(invitation: "Name = phone\nIfconfig = 10.243.42.42/16\nName = gate\nAddress = 10.243.0.1")
    }
}

@Test func joinGoesOnWithTheSameLinkOnly() throws {
    let container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: container) }
    let store = NetworkStore(container: container)
    func put(_ name: String, _ text: String, in directory: URL) throws {
        try Data(text.utf8).write(to: directory.appendingPathComponent(name))
    }
    func exists(_ name: String, in directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path)
    }
    struct Unreachable: Error {}

    #expect(throws: Unreachable.self) {
        try store.join("first") { directory in
            try put("key", "", in: directory)
            throw Unreachable()
        }
    }
    #expect(store.unfinished == "first")
    #expect(throws: Unreachable.self) {
        try store.join("first") { directory in
            #expect(exists("key", in: directory))
            throw Unreachable()
        }
    }
    #expect(throws: InvitationError.noAddress) {
        try store.join("second") { directory in
            #expect(!exists("key", in: directory))
            try put("invitation-data", "Name = phone", in: directory)
            try put("tinc.conf", "", in: directory)
        }
    }
    #expect(try store.unfinished == nil && store.config() == nil)

    // Received, but not moved.
    try FileManager.default.createDirectory(at: store.network, withIntermediateDirectories: true)
    #expect(throws: CocoaError.self) {
        try store.join("third") { directory in
            try put("invitation-data", "Name = phone\nIfconfig = 10.0.0.2/24", in: directory)
            try put("tinc-up", "", in: directory)
            try put("tinc.conf", "", in: directory)
        }
    }
    try FileManager.default.removeItem(at: store.network)
    #expect(store.unfinished == "third")
    try store.join("third") { _ in Issue.record("asked again") }
    #expect(try store.config()?.name == "phone")
    #expect(!exists("tinc-up", in: store.network) && !exists("join.link", in: store.network))
    #expect(store.unfinished == nil)
}

@Test func logKeepsTheNewestLines() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let log = LogFile(url, maxBytes: 1000)
    for i in 0..<100 { log.append("line \(i)", at: Date(timeIntervalSince1970: 0.25)) }
    let lines = log.read().split(separator: "\n")
    #expect(lines.last == "1970-01-01T00:00:00.250Z line 99")
    #expect((10..<40).contains(lines.count))
    #expect(lines.allSatisfy { $0.hasPrefix("1970-01-01T00:00:00.250Z line ") })
}

@Test func readsTheReplyToNodes() {
    let nodes = """
        18 3 gate 1f40fc92da24 192.0.2.1 port 655 0 0 0 0 0 12 - - 0 0 0 0 0 -1 0 0 0 0
        18 3 phone 1f40fc92da25 MYSELF port 655 0 0 0 0 0 10 - - 0 0 0 0 0 -1 0 0 0 0
        18 3 old 1f40fc92da26 unknown port unknown 0 0 0 0 0 2 - - 0 0 0 0 0 -1 0 0 0 0
        18 3
        """
    #expect(DaemonStatus(asleep: false, nodes: nodes, own: "phone").online == ["gate"])
    #expect(controlResult("18 18 540") == 540)
    #expect(controlResult(nil) == nil)
}

@Test(arguments: [
    ("[INFO  tincd::ondemand] Waking up: WAKE from hub", false),
    ("[INFO  tincd::ondemand] No traffic for 20 seconds, going to sleep", true),
    ("[INFO  tincd::ondemand] hub holds our doorbell", true),
    ("[INFO  tincd::ondemand] No doorbell, trying again in 5 s", true),
    ("[INFO  tincd] Ready", nil),
    ("[INFO  tincd::ondemand] Left the doorbell at hub", nil),
])
func followsTheLog(line: String, asleep: Bool?) {
    #expect(sleeps(after: line) == asleep)
}

@Test func checksOnlyWhenDue() {
    var schedule = CheckSchedule()
    let now = ContinuousClock.now
    #expect(schedule.isDue(at: now))
    schedule.checked(answer: 540, at: now)
    #expect(!schedule.isDue(at: now + .seconds(539)))
    #expect(schedule.isDue(at: now + .seconds(540)))
    schedule.checked(answer: nil, at: now)
    #expect(!schedule.isDue(at: now + .seconds(59)))
    #expect(schedule.isDue(at: now + .seconds(60)))
    schedule.checked(answer: -1, at: now)
    #expect(!schedule.isDue(at: now + .seconds(100_000)))
}

#if canImport(Darwin)
@Test func pipeTakesABurstBothWays() async throws {
    let pipe = try PacketPipe()
    defer { close(pipe.daemonEnd) }
    let packets = (0..<200).map { Data(repeating: $0, count: 1400) }
    pipe.send(packets)
    var buffer = [UInt8](repeating: 0, count: 2048)
    for packet in packets {
        #expect(recv(pipe.daemonEnd, &buffer, buffer.count, 0) == 1400)
        #expect(buffer[0] == packet[0])
    }

    let (stream, delivered) = AsyncStream.makeStream(of: [Data].self)
    pipe.receive(on: DispatchQueue(label: "test")) { delivered.yield($0) }
    for packet in packets {
        _ = packet.withUnsafeBytes { send(pipe.daemonEnd, $0.baseAddress, $0.count, 0) }
    }
    var received: [Data] = []
    for await some in stream {
        received += some
        if received.count == packets.count { break }
    }
    #expect(received == packets)
    pipe.close()
}
#endif
