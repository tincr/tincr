import NetworkExtension
import Observation
import SwiftUI
import TincrKit

@MainActor @Observable
final class Model {
    let store: NetworkStore
    let vpn = VPN()
    /// Nil before joining.
    private(set) var config: NetworkConfig?
    private(set) var joining = false
    private(set) var problem: Problem?
    /// Nil while tincd does not run.
    private(set) var status: DaemonStatus?

    init(store: NetworkStore) {
        self.store = store
        config = try? store.config()
    }

    func join(_ text: String) async {
        guard let url = invitationURL(in: text) else {
            problem = Problem(text: "This is not a complete invitation link. Copy the whole link again.")
            return
        }
        joining = true
        problem = nil
        let store = store
        let result = await Task.detached {
            Result { try store.join(url) { try tincJoin(url, in: $0) } }
        }.value
        joining = false
        do {
            try result.get()
            config = try store.config()
        } catch {
            problem = Problem(joining: error)
        }
    }

    func turn(on: Bool) async {
        problem = nil
        do {
            if on { try await vpn.start(for: config?.network) } else { vpn.stop() }
        } catch NEVPNError.configurationReadWriteFailed {
            // What iOS reports after "Don’t Allow".
            problem = Problem(text: "tincr needs the permission to add a VPN. Turn it on again and choose Allow.")
        } catch {
            problem = Problem(text: "The VPN did not start.", details: "\(error)")
        }
    }

    func refresh() async {
        await vpn.load()
        status = await vpn.daemonStatus()
        if vpn.status == .connected {
            problem = nil
        } else if vpn.status == .disconnected, let error = await vpn.lastError() {
            problem = Problem(text: "The VPN turned itself off.", details: "\(error)")
        }
    }
}

extension Problem {
    init(joining error: Error) {
        details = "\(error)"
        switch error {
        case InvitationError.noAddress:
            text = "This invitation has no address for this device. Ask for a new one and show them this message."
        case is InvitationError:
            text = "This invitation can’t work on this device. Ask for a new one and show them this message."
        case let error as TincrError where error.code == 2:
            text = "Can’t reach the other computer. Check your internet connection, or ask whether it is switched on. Your invitation still works."
        case let error as TincrError where error.code == 3:
            text = "Joining didn’t work. Try again. If it fails again, the invitation was probably used already or has expired. Ask for a new one."
        default:
            text = "Joining didn’t work. Try again. If it fails again, ask for a new invitation."
        }
        if let error = error as? TincrError { details = error.message }
    }
}

/// Our entry in the VPN settings of iOS.
@MainActor @Observable
final class VPN {
    private(set) var status = NEVPNStatus.invalid
    @ObservationIgnored private var manager: NETunnelProviderManager?

    var isOn: Bool { [.connected, .connecting, .reasserting].contains(status) }

    func load() async {
        // Entries of other apps are not in the list.
        if manager == nil { manager = try? await NETunnelProviderManager.loadAllFromPreferences().first }
        status = manager?.connection.status ?? .invalid
    }

    /// iOS asks for permission the first time.
    func start(for network: String?) async throws {
        let manager = manager ?? NETunnelProviderManager()
        let tunnel = NETunnelProviderProtocol()
        tunnel.providerBundleIdentifier = (Bundle.main.bundleIdentifier ?? "") + ".tunnel"
        // iOS wants one and shows it.
        tunnel.serverAddress = network ?? "tincr"
        manager.protocolConfiguration = tunnel
        manager.localizedDescription = "tincr"
        manager.isEnabled = true
        try await manager.saveToPreferences()
        // A new entry cannot be started before it is loaded again.
        try await manager.loadFromPreferences()
        self.manager = manager
        try manager.connection.startVPNTunnel()
        status = manager.connection.status
    }

    func stop() {
        manager?.connection.stopVPNTunnel()
        status = .disconnecting
    }

    func daemonStatus() async -> DaemonStatus? {
        guard status == .connected, let session = manager?.connection as? NETunnelProviderSession else { return nil }
        let reply = await withCheckedContinuation { continuation in
            do {
                try session.sendProviderMessage(Data([0])) { continuation.resume(returning: $0) }
            } catch {
                continuation.resume(returning: nil)
            }
        }
        return reply.flatMap { try? JSONDecoder().decode(DaemonStatus.self, from: $0) }
    }

    /// Why the tunnel ended, nil if the user turned it off.
    func lastError() async -> Error? {
        do {
            try await manager?.connection.fetchLastDisconnectError()
            return nil
        } catch {
            return error
        }
    }
}
