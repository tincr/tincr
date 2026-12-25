import Foundation

/// An IPv4 or IPv6 address. Names are never looked up.
public struct IPAddress: Hashable, CustomStringConvertible {
    let bytes: [UInt8]

    public var isIPv6: Bool { bytes.count == 16 }

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    public init?(_ text: String) {
        for (family, size) in [(AF_INET, 4), (AF_INET6, 16)] {
            var bytes = [UInt8](repeating: 0, count: size)
            if inet_pton(family, text, &bytes) == 1 {
                self.bytes = bytes
                return
            }
        }
        return nil
    }

    public var description: String {
        var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        inet_ntop(isIPv6 ? AF_INET6 : AF_INET, bytes, &text, socklen_t(text.count))
        return String(cString: text)
    }

    var isAny: Bool { bytes.allSatisfy { $0 == 0 } }
    var isLoopback: Bool { isIPv6 ? bytes == [UInt8](repeating: 0, count: 15) + [1] : bytes[0] == 127 }
    var isLinkLocal: Bool {
        isIPv6 ? bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80 : bytes[0] == 169 && bytes[1] == 254
    }
    var isMulticast: Bool { isIPv6 ? bytes[0] == 0xFF : bytes[0] & 0xF0 == 0xE0 }
}

/// An address with the length of its network part.
public struct Subnet: Hashable, CustomStringConvertible {
    public let address: IPAddress
    public let prefix: Int

    init(_ address: IPAddress, prefix: Int) {
        self.address = address
        self.prefix = prefix
    }

    /// `ADDRESS/PREFIX`. Nil for loopback, which no tunnel can have.
    init?(_ text: String) {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let address = IPAddress(String(parts[0])), let prefix = Int(parts[1]),
            (0...address.bytes.count * 8).contains(prefix), !address.isLoopback
        else { return nil }
        self.init(address, prefix: prefix)
    }

    public var description: String { "\(address)/\(prefix)" }

    public var mask: IPAddress {
        IPAddress(bytes: address.bytes.indices.map { i in
            let bits = min(max(prefix - i * 8, 0), 8)
            return UInt8(truncatingIfNeeded: 0xFF00 >> bits)
        })
    }

    /// Without the host part.
    public var network: Subnet {
        Subnet(IPAddress(bytes: zip(address.bytes, mask.bytes).map { $0 & $1 }), prefix: prefix)
    }

    func contains(_ other: IPAddress) -> Bool {
        other.isIPv6 == address.isIPv6 && Subnet(other, prefix: prefix).network == network
    }
}
