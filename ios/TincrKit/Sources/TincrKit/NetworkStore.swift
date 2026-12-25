import Foundation

/// Finds `HOST[:PORT]/SLUG` in a link or a whole message.
public func invitationURL(in text: String) -> String? {
    let link = #/(\[[^\s\]]+\]|[^\s/:\[\]<>()"']+)(:\d+)?/[0-9A-Za-z_-]{48}(?![0-9A-Za-z_-])/#
    return text.firstMatch(of: link).map { String($0.output.0) }
}

/// The joined network, in a directory that app and tunnel share.
public struct NetworkStore {
    /// tincd's configuration. It is there or not, never in between.
    public let network: URL
    public let log: LogFile
    private let joining: URL

    public init(container: URL) {
        network = container.appendingPathComponent("network")
        joining = container.appendingPathComponent("joining")
        log = LogFile(container.appendingPathComponent("tincr.log"))
    }

    /// Nil before joining.
    public func config() throws -> NetworkConfig? {
        try Self.config(in: network)
    }

    /// The link of a join that did not finish.
    public var unfinished: String? {
        try? String(contentsOf: link, encoding: .utf8)
    }

    /// Runs `exchange` in a directory of its own. What it leaves there when it
    /// fails is there again for the next try with the same link.
    public func join(_ url: String, exchange: (URL) throws -> Void) throws {
        let files = FileManager.default
        if unfinished != url {
            try? files.removeItem(at: joining)
            try files.createDirectory(at: joining, withIntermediateDirectories: true)
            try protect(joining)
            try Data(url.utf8).write(to: link)
        }
        // tinc writes tinc.conf last.
        if try Self.config(in: joining) == nil { try exchange(joining) }
        do {
            guard try Self.config(in: joining) != nil else { throw CocoaError(.fileNoSuchFile) }
        } catch let error as InvitationError {
            try? files.removeItem(at: joining)
            throw error
        }
        // iOS cannot run scripts.
        try? files.removeItem(at: joining.appendingPathComponent("tinc-up"))
        // The invitation is used up: until the move, only the link leads back.
        try files.moveItem(at: joining, to: network)
        try? files.removeItem(at: network.appendingPathComponent(link.lastPathComponent))
    }

    private var link: URL { joining.appendingPathComponent("join.link") }

    private static func config(in directory: URL) throws -> NetworkConfig? {
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("tinc.conf").path) else {
            return nil
        }
        let invitation = directory.appendingPathComponent("invitation-data")
        return try NetworkConfig(invitation: String(contentsOf: invitation, encoding: .utf8))
    }

    /// The private key stays on this device, and the tunnel can read it while
    /// the phone is locked. New files inherit the protection.
    private func protect(_ directory: URL) throws {
        #if os(iOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: directory.path)
        var directory = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        #endif
    }
}
