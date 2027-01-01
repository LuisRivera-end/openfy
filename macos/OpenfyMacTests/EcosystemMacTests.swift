import Network
import XCTest
@testable import Openfy

/// The Mac half of the end to end check. See `EcosystemWire`.
@MainActor
final class EcosystemMacTests: XCTestCase {
    private var mac: MacServices { .shared }

    func testObeysThePhone() async throws {
        let folder = try EcosystemWire.folder()
        mac.link.start()
        defer { mac.close() }
        try Data().write(to: folder.appendingPathComponent("mac-lista"))
        var number = 1
        let deadline = ContinuousClock.now.advanced(by: .seconds(780))
        while ContinuousClock.now < deadline {
            let url = folder.appendingPathComponent("orden-\(number).json")
            guard let order = EcosystemWire.read(EcosystemWire.Order.self, from: url) else {
                try await Task.sleep(for: .milliseconds(50))
                continue
            }
            var reply = EcosystemWire.Reply()
            do { try await obey(order) } catch { reply.error = error.localizedDescription }
            reply.mac = state()
            try EcosystemWire.write(reply, to: folder.appendingPathComponent("respuesta-\(number).json"))
            if order.name == "fin" { return }
            number += 1
        }
        XCTFail("El iPhone no terminó")
    }

    /// What Bonjour tells this process: the result of publishing from it and every service it sees.
    private func reportBonjour() async throws {
        final class Watcher: NSObject, NetServiceDelegate {
            var result = "sin respuesta"
            func netServiceDidPublish(_ sender: NetService) { result = "publicado" }
            func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) { result = "rechazado \(errorDict)" }
        }
        var lines: [String] = []
        for peerToPeer in [false, true] {
            let watcher = Watcher()
            let service = NetService(domain: "local.", type: SyncProtocol.serviceType + ".", name: "Prueba \(peerToPeer)", port: 45679)
            service.includesPeerToPeer = peerToPeer
            service.delegate = watcher
            service.publish()
            try await Task.sleep(for: .seconds(2))
            lines.append("Publicar desde la app (directo: \(peerToPeer)): \(watcher.result)")
            service.stop()
        }
        let browser = NWBrowser(for: .bonjour(type: SyncProtocol.serviceType, domain: "local."), using: NWParameters())
        browser.start(queue: .main)
        try await Task.sleep(for: .seconds(3))
        lines.append("La Mac ve (\(browser.state)): \(browser.browseResults.map { "\($0.endpoint)" })")
        browser.cancel()
        try lines.joined(separator: "\n").write(to: EcosystemWire.folder().appendingPathComponent("bonjour-mac.txt"),
                                                 atomically: true, encoding: .utf8)
    }

    private func phone() throws -> LinkPeer {
        guard let peer = mac.link.peers.first(where: \.canControl) else { throw LinkFailure.unavailable }
        return peer
    }

    private func control(_ command: RemoteCommand) async throws {
        mac.link.select(try phone())
        defer { mac.link.select(nil) }
        let result = await mac.link.send(command)
        guard result == .accepted else { throw EcosystemWire.Timeout(what: "orden al iPhone: \(result)") }
    }

    private func obey(_ order: EcosystemWire.Order) async throws {
        switch order.name {
        case "estado", "fin": break
        case "ofrecer":
            mac.link.beginPairing()
            try await EcosystemWire.wait("oferta de la Mac") { mac.link.pairingOffer != nil }
            try await reportBonjour()
        case "comparar":
            try await EcosystemWire.wait("número en la Mac") {
                if case .compare = mac.link.pairing { return true }
                return false
            }
        case "aceptar": mac.link.acceptPairing()
        case "rechazar": mac.link.rejectPairing()
        case "cerrar-vinculo": mac.link.endPairing()
        case "favorita":
            try mac.services.library.toggleFavorite(YouTubeSong(videoId: order.value ?? "", title: "Desde la Mac",
                                                                artists: ["Prueba"], duration: 200))
        case "pausar-iphone": try await control(.pause)
        case "reproducir-iphone": try await control(.play)
        case "continuar-aqui": try await mac.link.continueHere(from: phone())
        case "pasar-al-iphone": try await mac.link.play(on: phone())
        case "pausar": mac.local.perform(.pause)
        case "cortar": mac.link.stop()
        case "volver": mac.link.start()
        default: throw EcosystemWire.Timeout(what: "orden desconocida \(order.name)")
        }
    }

    private func state() -> EcosystemWire.MacState {
        let library = mac.services.library
        let local = mac.local.sample()
        var value = EcosystemWire.MacState()
        if case .compare(let code, _) = mac.link.pairing { value.code = code }
        if let offer = mac.link.pairingOffer, let pair = PairingPayload.parse(offer.androidJSON) {
            value.host = pair.ips.first
            value.port = pair.port
            value.serviceId = pair.id
        }
        value.devices = mac.link.peers.count
        value.online = mac.link.peers.contains(where: \.canControl)
        value.favorites = library.favoriteIds.sorted()
        for list in library.playlists { value.playlists[list.name] = list.entryIds.count }
        value.files = library.songs.filter { $0.isLocal && library.localFileURL(for: $0) != nil }.map(\.title).sorted()
        value.style = mac.services.themeStore.style.rawValue
        value.firstBand = EqualizerSettings.shared.gains.first ?? 0
        value.status = local.status.rawValue
        value.title = local.track?.title
        value.position = local.position
        value.queue = mac.services.playback.queue.count
        value.volume = local.volume
        if let peer = try? phone() {
            let selected = mac.link.target
            mac.link.select(peer)
            value.remoteStatus = mac.link.remote?.status.rawValue
            value.remoteTitle = mac.link.remote?.track?.title
            mac.link.select(selected)
        }
        value.failure = mac.link.failure.map { "\($0)" }
        return value
    }
}
