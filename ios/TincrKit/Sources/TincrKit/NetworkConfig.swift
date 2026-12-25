import Foundation

/// The invitation cannot work on this device, now or later.
public enum InvitationError: Error, Equatable {
    /// No usable `Ifconfig` line.
    case noAddress
    /// It could only be reached through the tunnel it is needed for.
    case peerInsideRoute(peer: String, route: String)
}

/// What an invitation says about this device's end of the tunnel.
public struct NetworkConfig: Equatable {
    public static let mtu = 1400

    /// This device's node name.
    public let name: String
    public let network: String?
    public let addresses: [Subnet]
    public let routes: [Subnet]
    /// tincd answers here for `dnsSuffix`. Empty without one.
    public let dnsServers: [IPAddress]
    public let dnsSuffix: String?

    /// Reads the file `invitation-data` of a joined network. The part up to
    /// the second `Name` is ours, the rest are host files of peers.
    public init(invitation: String) throws {
        var name: String?
        var network: String?
        var addresses: [Subnet] = []
        var routes: [Subnet] = []
        var dns: [IPAddress] = []
        var suffix = ""
        var peers: [IPAddress] = []
        var ours = true
        for (key, value) in invitation.split(whereSeparator: \.isNewline).map(Self.entry) {
            if key == "name" {
                ours = name == nil || name == value
                name = name ?? value
            }
            switch key {
            case "address" where !ours:
                IPAddress(value.prefix { !$0.isWhitespace }.description).map { peers.append($0) }
            case _ where !ours:
                break
            case "netname":
                network = value
            case "ifconfig":
                if let subnet = Subnet(value), !subnet.address.isAny { addresses.append(subnet) }
            case "route":
                Subnet(value.prefix { !$0.isWhitespace }.description).map { routes.append($0.network) }
            case "dnsaddress":
                IPAddress(value).map { dns.append($0) }
            case "dnssuffix":
                suffix = value.trimmingCharacters(in: ["."])
            default:
                break
            }
        }
        guard let name, !addresses.isEmpty else { throw InvitationError.noAddress }
        for peer in peers {
            if let route = (routes + addresses.map(\.network)).first(where: { $0.contains(peer) }) {
                throw InvitationError.peerInsideRoute(peer: "\(peer)", route: "\(route)")
            }
        }
        self.name = name
        self.network = network
        self.addresses = addresses
        self.routes = routes
        // tincd starts only with both, and answers on one address per family.
        let usable = Self.isDomain(suffix) ? Self.servers(dns, own: addresses.map(\.address)) : []
        dnsServers = usable
        dnsSuffix = usable.isEmpty ? nil : suffix
    }

    /// For tincd, one `KEY=VALUE` per line.
    public var daemonOptions: String {
        // iOS picks a free port, and peers learn it from the handshake.
        (["Port=0"] + dnsServers.map { "DNSAddress=\($0)" } + (dnsSuffix.map { ["DNSSuffix=\($0)"] } ?? []))
            .joined(separator: "\n")
    }

    /// tinc keys end at whitespace or `=`.
    private static func entry(_ line: Substring) -> (key: String, value: String) {
        let line = line.trimmingCharacters(in: .whitespaces)
        let key = line.prefix { !$0.isWhitespace && $0 != "=" }
        var value = line.dropFirst(key.count).drop(while: \.isWhitespace)
        if value.first == "=" { value = value.dropFirst().drop(while: \.isWhitespace) }
        return (key.lowercased(), String(value))
    }

    private static func servers(_ dns: [IPAddress], own: [IPAddress]) -> [IPAddress] {
        let usable = dns.filter { server in
            !server.isAny && !server.isLoopback && !server.isLinkLocal && !server.isMulticast
                && !own.contains(server) && own.contains { $0.isIPv6 == server.isIPv6 }
        }
        return [true, false].compactMap { v6 in usable.first { $0.isIPv6 == v6 } }
    }

    private static func isDomain(_ name: String) -> Bool {
        name.wholeMatch(of: #/[0-9A-Za-z_-]{1,63}(\.[0-9A-Za-z_-]{1,63})*/#) != nil
    }
}
