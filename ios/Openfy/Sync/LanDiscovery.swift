import Combine
import Foundation
import Network

/// An Openfy host discovered on the local network via Bonjour (`_openfy._tcp`).
struct DiscoveredPC: Identifiable, Hashable, Sendable {
    var id: String { serviceId }
    let serviceName: String
    let serviceId: String
    let name: String
    let host: String
    let port: Int
    var kind: SyncPeerKind = .pc
    var supportsLink = false

    static func privateIPv4(_ ip: String) -> Bool {
        guard LanSyncValidation.isValidIPv4(ip) else { return false }
        let parts = ip.split(separator: ".")
        guard parts.count == 4, let second = Int(parts[1]) else { return false }
        return parts[0] == "10" || (parts[0] == "172" && (16...31).contains(second))
            || (parts[0] == "192" && second == 168)
    }
}

/// Discovers Openfy instances advertising `_openfy._tcp` in `local.` using `NWBrowser`.
@MainActor
final class LanDiscovery: ObservableObject {
    static let localNetworkDeniedMessage = "Permite el acceso a la red local en Ajustes para encontrar tu PC."

    @Published private(set) var services: [DiscoveredPC] = []
    @Published private(set) var isSearching = false
    @Published private(set) var localNetworkDenied = false
    @Published private(set) var permissionMessage: String?

    /// Invoked whenever a Bonjour service resolves to a valid IPv4 host and port.
    var onServiceResolved: ((DiscoveredPC) -> Void)?

    var excludedServiceId: String?
    private var generation = UUID()
    private let controller = BrowserController()
    private var resolvedByServiceName: [String: DiscoveredPC] = [:]

    deinit {
        controller.stop()
    }

    func start() {
        localNetworkDenied = false
        permissionMessage = nil
        isSearching = true
        let epoch = UUID()
        generation = epoch
        controller.start(
            onResolved: { [weak self] pc in
                DispatchQueue.main.async { [weak self] in
                    guard self?.generation == epoch else { return }
                    self?.handleResolved(pc)
                }
            },
            onRemoved: { [weak self] serviceName in
                DispatchQueue.main.async { [weak self] in
                    guard self?.generation == epoch else { return }
                    self?.handleRemoved(serviceName)
                }
            },
            onStateChange: { [weak self] state in
                DispatchQueue.main.async { [weak self] in
                    guard self?.generation == epoch else { return }
                    self?.handleBrowserState(state)
                }
            }
        )
    }

    func stop() {
        generation = UUID()
        controller.stop()
        isSearching = false
        resolvedByServiceName.removeAll()
        services = []
    }

    private func handleResolved(_ pc: DiscoveredPC) {
        guard pc.kind != .mac || DiscoveredPC.privateIPv4(pc.host),
              pc.serviceId.lowercased() != excludedServiceId?.lowercased(),
              resolvedByServiceName.count < 128 || resolvedByServiceName[pc.serviceName] != nil else { return }
        #if os(macOS)
        guard pc.kind == .pc else { return }
        #endif
        resolvedByServiceName[pc.serviceName] = pc
        publishServices()
        onServiceResolved?(pc)
    }

    private func handleRemoved(_ serviceName: String) {
        resolvedByServiceName.removeValue(forKey: serviceName)
        publishServices()
    }

    private func handleBrowserState(_ state: BrowserStateEvent) {
        switch state {
        case .ready:
            isSearching = true
            localNetworkDenied = false
            permissionMessage = nil
        case .denied:
            isSearching = false
            localNetworkDenied = true
            permissionMessage = Self.localNetworkDeniedMessage
        case .stopped:
            isSearching = false
        }
    }

    private func publishServices() {
        var seenIds = Set<String>()
        var unique: [DiscoveredPC] = []
        for pc in resolvedByServiceName.values {
            let key = pc.serviceId.lowercased()
            if seenIds.insert(key).inserted {
                unique.append(pc)
            }
        }
        services = unique.sorted { lhs, rhs in
            let leftName = lhs.name.localizedLowercase
            let rightName = rhs.name.localizedLowercase
            if leftName != rightName { return leftName < rightName }
            return lhs.host < rhs.host
        }
    }
}

private enum BrowserStateEvent: Sendable {
    case ready
    case denied
    case stopped
}

private struct ParsedTxtMetadata: Sendable {
    let serviceName: String
    let serviceId: String
    let displayName: String
    let kind: SyncPeerKind
    let supportsLink: Bool
}

/// Owns the `NWBrowser` and resolution `NWConnection`s on a dedicated serial queue so
/// `LanDiscovery.deinit` can cancel everything safely without MainActor isolation issues.
private final class BrowserController: @unchecked Sendable {
    // kDNSServiceErr_PolicyDenied (-65570) from <dns_sd.h> when iOS Local Network permission is denied.
    private static let dnsPolicyDeniedErrorCode: Int32 = -65570

    private let queue = DispatchQueue(label: "app.openfy.ios.sync.discovery")
    private let lock = NSLock()
    private var browser: NWBrowser?
    private var activeResolutions: [String: NWConnection] = [:]

    func start(
        onResolved: @escaping @Sendable (DiscoveredPC) -> Void,
        onRemoved: @escaping @Sendable (String) -> Void,
        onStateChange: @escaping @Sendable (BrowserStateEvent) -> Void
    ) {
        stop()

        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(
            type: SyncProtocol.serviceType,
            domain: "local."
        )
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        let newBrowser = NWBrowser(for: descriptor, using: parameters)

        newBrowser.stateUpdateHandler = { state in
            switch state {
            case .ready:
                onStateChange(.ready)
            case .waiting(let error), .failed(let error):
                if Self.isLocalNetworkDenied(error) {
                    onStateChange(.denied)
                } else {
                    onStateChange(.stopped)
                }
            case .cancelled:
                onStateChange(.stopped)
            default:
                break
            }
        }

        newBrowser.browseResultsChangedHandler = { [weak self, weak newBrowser] results, changes in
            guard let self, let newBrowser, self.lock.withLock({ self.browser === newBrowser }) else { return }
            for change in changes {
                switch change {
                case .removed(let oldResult):
                    if case let .service(name, _, _, _) = oldResult.endpoint {
                        self.cancelResolution(serviceName: name)
                        onRemoved(name)
                    }
                case .added(let result):
                    self.resolveIfValid(result, browser: newBrowser, onResolved: onResolved)
                case .changed(old: _, new: let newResult, flags: _):
                    self.resolveIfValid(newResult, browser: newBrowser, onResolved: onResolved)
                case .identical:
                    break
                @unknown default:
                    break
                }
            }
            if changes.isEmpty {
                for result in results {
                    self.resolveIfValid(result, browser: newBrowser, onResolved: onResolved)
                }
            }
        }

        lock.withLock {
            browser = newBrowser
        }
        newBrowser.start(queue: queue)
    }

    func stop() {
        let (oldBrowser, oldConnections): (NWBrowser?, [NWConnection]) = lock.withLock {
            let b = browser
            browser = nil
            let conns = Array(activeResolutions.values)
            activeResolutions.removeAll()
            return (b, conns)
        }
        oldBrowser?.cancel()
        for connection in oldConnections {
            connection.cancel()
        }
    }

    private func resolveIfValid(
        _ result: NWBrowser.Result, browser: NWBrowser,
        onResolved: @escaping @Sendable (DiscoveredPC) -> Void
    ) {
        guard let metadata = Self.parseTxtMetadata(from: result) else { return }

        cancelResolution(serviceName: metadata.serviceName)

        let params = NWParameters.tcp
        if let ipOptions = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ipOptions.version = .v4
        }

        let connection = NWConnection(to: result.endpoint, using: params)
        guard lock.withLock({
            guard self.browser === browser, activeResolutions.count < 32 else { return false }
            activeResolutions[metadata.serviceName] = connection
            return true
        }) else { return }

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let connection, self?.lock.withLock({ self?.activeResolutions[metadata.serviceName] === connection }) == true else { return }
            switch state {
            case .ready:
                if let resolved = Self.extractIPv4Endpoint(from: connection.currentPath?.remoteEndpoint) {
                    let pc = DiscoveredPC(
                        serviceName: metadata.serviceName,
                        serviceId: metadata.serviceId,
                        name: metadata.displayName,
                        host: resolved.host,
                        port: resolved.port, kind: metadata.kind, supportsLink: metadata.supportsLink
                    )
                    onResolved(pc)
                }
                self?.finishResolution(serviceName: metadata.serviceName, connection: connection)
            case .failed, .cancelled:
                self?.finishResolution(serviceName: metadata.serviceName, connection: connection)
            default:
                break
            }
        }

        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 15) { [weak self, weak connection] in
            if let connection { self?.finishResolution(serviceName: metadata.serviceName, connection: connection) }
        }
    }

    private func cancelResolution(serviceName: String) {
        let existing: NWConnection? = lock.withLock {
            activeResolutions.removeValue(forKey: serviceName)
        }
        existing?.cancel()
    }

    private func finishResolution(serviceName: String, connection: NWConnection) {
        let shouldCancel: Bool = lock.withLock {
            if activeResolutions[serviceName] === connection {
                activeResolutions.removeValue(forKey: serviceName)
                return true
            }
            return false
        }
        if shouldCancel {
            connection.cancel()
        }
    }

    private static func isLocalNetworkDenied(_ error: NWError) -> Bool {
        if case let .dns(dnsError) = error {
            return dnsError == dnsPolicyDeniedErrorCode
        }
        return false
    }

    private static func parseTxtMetadata(from result: NWBrowser.Result) -> ParsedTxtMetadata? {
        guard case let .service(serviceName, _, _, _) = result.endpoint else { return nil }
        guard case let .bonjour(txtRecord) = result.metadata else { return nil }

        guard txtValue(txtRecord, key: "v") == String(SyncProtocol.version) else { return nil }
        guard let serviceId = txtValue(txtRecord, key: "id")?.trimmingCharacters(in: .whitespacesAndNewlines),
              LanSyncValidation.isValidUuid(serviceId)
        else {
            return nil
        }

        let rawName = txtValue(txtRecord, key: "name")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName: String
        if let rawName, !rawName.isEmpty {
            displayName = rawName
        } else if serviceName.hasPrefix("Openfy ") {
            let stripped = String(serviceName.dropFirst("Openfy ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            displayName = stripped.isEmpty ? serviceName : stripped
        } else {
            displayName = serviceName
        }

        return ParsedTxtMetadata(
            serviceName: serviceName,
            serviceId: serviceId,
            displayName: displayName,
            kind: txtValue(txtRecord, key: "os") == "mac" ? .mac : .pc,
            supportsLink: txtValue(txtRecord, key: "link") == "1"
        )
    }

    private static func txtValue(_ record: NWTXTRecord, key: String) -> String? {
        guard let entry = record.getEntry(for: key) else { return nil }
        switch entry {
        case .string(let value):
            return value
        case .data(let data):
            return String(data: data, encoding: .utf8)
        default:
            return nil
        }
    }

    private static func extractIPv4Endpoint(from endpoint: NWEndpoint?) -> (host: String, port: Int)? {
        guard case let .hostPort(host, port) = endpoint else { return nil }
        guard case let .ipv4(ipv4Address) = host else { return nil }
        guard !ipv4Address.isLoopback, !ipv4Address.isLinkLocal else { return nil }

        let bytes = Array(ipv4Address.rawValue)
        guard bytes.count == 4 else { return nil }
        let ipString = "\(bytes[0]).\(bytes[1]).\(bytes[2]).\(bytes[3])"
        let portInt = Int(port.rawValue)
        guard LanSyncValidation.isValidIPv4(ipString), LanSyncValidation.isValidPort(portInt) else {
            return nil
        }
        return (host: ipString, port: portInt)
    }
}
