import Network
import NetworkExtension
import TincrKit

/// Runs tincd between the packets of iOS and the network below.
final class PacketTunnelProvider: NEPacketTunnelProvider {
    // Everything below is used on it only, except the log.
    private let queue = DispatchQueue(label: "tincr")
    /// Nil once iOS knows whether the tunnel has started.
    private var starting: ((Error?) -> Void)?
    private var daemon: Daemon?
    private var pipe: PacketPipe?
    private var paths: NWPathMonitor?
    private var network: String?
    private var gateways: [Network.NWEndpoint] = []
    private var asleep = false
    private var schedule = CheckSchedule()
    private var name = ""

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        queue.async { [self] in
            starting = completionHandler
            do { try configure() } catch { stop(error) }
        }
    }

    private func configure() throws {
        guard let store = NetworkStore.shared, let config = try store.config() else {
            throw TincrError(message: "This device has not joined a network.")
        }
        Daemon.log { [weak self] line in
            store.log.append(line)
            guard let self, let asleep = sleeps(after: line) else { return }
            queue.async { self.asleep = asleep }
        }
        store.log.append("startTunnel")
        setTunnelNetworkSettings(NEPacketTunnelNetworkSettings(config)) { [self] error in
            queue.async { [self] in
                // iOS can stop the tunnel meanwhile.
                guard starting != nil else { return }
                if let error { return stop(error) }
                // The monitor first tells the network that is there now.
                let paths = NWPathMonitor()
                self.paths = paths
                paths.pathUpdateHandler = { [self] path in
                    if daemon != nil { return changed(to: path) }
                    guard starting != nil else { return }
                    do {
                        try start(store, config, on: path)
                        started(nil)
                    } catch {
                        stop(error)
                    }
                }
                paths.start(queue: queue)
            }
        }
    }

    private func started(_ error: Error?) {
        starting?(error)
        starting = nil
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        NetworkStore.shared?.log.append("stopTunnel, reason \(reason.rawValue)")
        queue.async { [self] in
            stop(TincrError(message: "Turned off while starting."))
            completionHandler()
        }
    }

    override func sleep(completionHandler: @escaping () -> Void) {
        NetworkStore.shared?.log.append("sleep()")
        completionHandler()
    }

    override func wake() {
        NetworkStore.shared?.log.append("wake()")
        queue.async { [self] in
            guard let daemon, schedule.isDue() else { return }
            let answer = controlResult(daemon.request(ControlRequest.keepalive))
            schedule.checked(answer: answer)
            NetworkStore.shared?.log.append("checked the doorbell, next in \(answer.map(String.init) ?? "?") s")
        }
    }

    /// Any message asks for the status.
    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        queue.async { [self] in
            let status = daemon?.request(ControlRequest.nodes).map {
                DaemonStatus(asleep: asleep, nodes: $0, own: name)
            }
            completionHandler?(try? JSONEncoder().encode(status))
        }
    }

    private func start(_ store: NetworkStore, _ config: NetworkConfig, on path: Network.NWPath) throws {
        network = networkID(path)
        gateways = path.gateways
        name = config.name
        let pipe = try PacketPipe()
        self.pipe = pipe
        pipe.receive(on: queue) { [packetFlow] packets in
            let families = packets.map { NSNumber(value: $0[0] >> 4 == 6 ? AF_INET6 : AF_INET) }
            packetFlow.writePackets(packets, withProtocols: families)
        }
        let options = [config.daemonOptions, network.map { "NetworkId=\($0)" }].compactMap { $0 }
        daemon = try Daemon(
            directory: store.network, tunnel: pipe.daemonEnd, options: options.joined(separator: "\n")
        ) { [weak self] in
            self?.queue.async { self?.exited() }
        }
        read(into: pipe)
    }

    /// Asks for more only once these are sent, so they cannot pile up.
    private func read(into pipe: PacketPipe) {
        packetFlow.readPackets { [weak self, weak pipe] packets, _ in
            self?.queue.async {
                guard let self, let pipe else { return }
                pipe.send(packets)
                self.read(into: pipe)
            }
        }
    }

    private func changed(to path: Network.NWPath) {
        let network = networkID(path)
        // All Wi-Fi networks have the same ID.
        guard network != self.network || path.gateways != gateways else { return }
        self.network = network
        gateways = path.gateways
        NetworkStore.shared?.log.append("network: \(network ?? "none")")
        _ = daemon?.request(ControlRequest.networkChanged(network))
    }

    /// tincd has ended, asked to or not.
    private func exited() {
        guard daemon != nil else { return }
        let error = TincrError(message: "tincd has stopped, see the log.")
        stop(error)
        cancelTunnelWithError(error)
    }

    /// `error` is for iOS if it still waits for the start.
    private func stop(_ error: Error) {
        paths?.cancel()
        paths = nil
        // Cleared first: `exited` is still to come.
        let daemon = daemon
        self.daemon = nil
        daemon?.stop()
        pipe?.close()
        pipe = nil
        if starting != nil { NetworkStore.shared?.log.append("not started: \(error.localizedDescription)") }
        started(error)
    }
}

/// tincd remembers for each network how often its doorbell needs a check. The
/// name of a Wi-Fi needs the location permission, and iOS hides the operator.
private func networkID(_ path: Network.NWPath) -> String? {
    guard path.status == .satisfied else { return nil }
    if path.usesInterfaceType(.wifi) { return "wifi" }
    if path.usesInterfaceType(.cellular) { return "cell" }
    return "other"
}

extension NEPacketTunnelNetworkSettings {
    convenience init(_ config: NetworkConfig) {
        // Only shown in the settings: a mesh has no server.
        self.init(tunnelRemoteAddress: "127.0.0.1")
        mtu = NSNumber(value: NetworkConfig.mtu)
        let addresses = Dictionary(grouping: config.addresses) { $0.address.isIPv6 }
        let hosts = config.dnsServers.map { ($0, $0.isIPv6 ? 128 : 32) }
        let routes = config.addresses.map(\.network) + config.routes
        if let own = addresses[false] {
            let settings = NEIPv4Settings(
                addresses: own.map(\.address.description), subnetMasks: own.map(\.mask.description))
            settings.includedRoutes = routes.filter { !$0.address.isIPv6 }.map {
                NEIPv4Route(destinationAddress: "\($0.address)", subnetMask: "\($0.mask)")
            } + hosts.filter { !$0.0.isIPv6 }.map {
                NEIPv4Route(destinationAddress: "\($0.0)", subnetMask: "255.255.255.255")
            }
            ipv4Settings = settings
        }
        if let own = addresses[true] {
            let settings = NEIPv6Settings(
                addresses: own.map(\.address.description),
                // iOS ignores longer ones, WireGuard has the same limit.
                networkPrefixLengths: own.map { NSNumber(value: min($0.prefix, 120)) })
            settings.includedRoutes = routes.filter(\.address.isIPv6).map {
                NEIPv6Route(destinationAddress: "\($0.address)", networkPrefixLength: NSNumber(value: $0.prefix))
            } + hosts.filter(\.0.isIPv6).map {
                NEIPv6Route(destinationAddress: "\($0.0)", networkPrefixLength: 128)
            }
            ipv6Settings = settings
        }
        if let suffix = config.dnsSuffix {
            let dns = NEDNSSettings(servers: config.dnsServers.map(\.description))
            dns.matchDomains = [suffix]
            dnsSettings = dns
        }
    }
}
