import Combine
import Foundation
import Network

/// A Windows Openfy instance discovered on the local network via Bonjour (`_openfy._tcp`).
struct DiscoveredPC: Identifiable, Hashable, Sendable {
    var id: String { serviceId }
    let serviceName: String
    let serviceId: String
    let name: String
    let host: String
    let port: Int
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

    private let controller = BrowserController()
    private var resolvedByServiceName: [String: DiscoveredPC] = [:]

    deinit {
        controller.stop()
    }

    func start() {
        localNetworkDenied = false
        permissionMessage = nil
        isSearching = true
        controller.start(
            onResolved: { [weak self] pc in
                Task { @MainActor [weak self] in
                    self?.handleResolved(pc)
                }
            },
            onRemoved: { [weak self] serviceName in
                Task { @MainActor [weak self] in
                    self?.handleRemoved(serviceName)
                }
            },
            onStateChange: { [weak self] state in
                Task { @MainActor [weak self] in
                    self?.handleBrowserState(state)
                }
            }
        )
    }

    func stop() {
        controller.stop()
        isSearching = false
        resolvedByServiceName.removeAll()
        services = []
    }

    private func handleResolved(_ pc: DiscoveredPC) {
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

        newBrowser.browseResultsChangedHandler = { [weak self] results, changes in
            guard let self else { return }
            for change in changes {
                switch change {
                case .removed(let oldResult):
                    if case let .service(name, _, _, _) = oldResult.endpoint {
                        self.cancelResolution(serviceName: name)
                        onRemoved(name)
                    }
                case .added(let result):
                    self.resolveIfValid(result, onResolved: onResolved)
                case .changed(old: _, new: let newResult, flags: _):
                    self.resolveIfValid(newResult, onResolved: onResolved)
                case .identical:
                    break
                @unknown default:
                    break
                }
            }
            if changes.isEmpty {
                for result in results {
                    self.resolveIfValid(result, onResolved: onResolved)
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
        _ result: NWBrowser.Result,
        onResolved: @escaping @Sendable (DiscoveredPC) -> Void
    ) {
        guard let metadata = Self.parseTxtMetadata(from: result) else { return }

        cancelResolution(serviceName: metadata.serviceName)

        let params = NWParameters.tcp
        if let ipOptions = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ipOptions.version = .v4
        }

        let connection = NWConnection(to: result.endpoint, using: params)
        lock.withLock {
            activeResolutions[metadata.serviceName] = connection
        }

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                if let resolved = Self.extractIPv4Endpoint(from: connection.currentPath?.remoteEndpoint) {
                    let pc = DiscoveredPC(
                        serviceName: metadata.serviceName,
                        serviceId: metadata.serviceId,
                        name: metadata.displayName,
                        host: resolved.host,
                        port: resolved.port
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
            displayName: displayName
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
