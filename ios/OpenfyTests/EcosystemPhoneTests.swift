#if os(iOS)
import AVFoundation
import Network
import XCTest
@testable import Openfy

/// The iPhone half of the end to end check, and the one that directs it. See `EcosystemWire`.
@MainActor
final class EcosystemPhoneTests: XCTestCase {
    private var folder: URL!
    private var number = 0
    private var report: [String] = []
    private var foundMac = false
    private var services: AppServices { .shared }
    private var link: LinkModel { PhoneServices.shared.link }
    private var player: PlaybackController { services.playback }

    private static let favorite = "ecoFavori01"
    private static let other = "ecoFavori02"
    private static let songs = ["Ecosistema uno", "Ecosistema dos", "Ecosistema tres"]

    func testPhoneAndMacTogether() async throws {
        folder = try EcosystemWire.folder()
        defer { try? report.joined(separator: "\n").write(to: folder.appendingPathComponent("informe.md"), atomically: true, encoding: .utf8) }
        try await EcosystemWire.wait("la prueba de la Mac", seconds: 180) {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent("mac-lista").path)
        }
        do {
            try await run()
        } catch {
            report.append("- ❌ \(error.localizedDescription)")
            report.append("- iPhone: \(player.status), \(player.current?.title ?? "sin canción"), fallo \(String(describing: link.failure))")
            if let mac = try? await order("estado") { report.append("- Mac: \(mac)") }
            _ = try? await order("fin")
            link.stop()
            throw error
        }
    }

    private func run() async throws {
        try await seed()
        services.sync.handleScenePhase(.active)
        link.start()

        try await step("Vincular con un toque, rechazando antes una vez") { try await pair() }
        try await step("Traer todo desde el iPhone") { try await firstCopy() }
        try await step("Sincronizar en vivo en los dos sentidos") { try await liveSync() }
        try await step("Continuar en la Mac desde el iPhone") { try await pushToMac() }
        try await step("Controlar la Mac desde el iPhone") { try await controlMac() }
        try await step("Continuar en el iPhone lo que suena en la Mac") { try await pullToPhone() }
        try await step("Controlar el iPhone desde la Mac") { try await controlPhone() }
        try await step("Traspasar en los dos sentidos desde la Mac") { try await macDirects() }
        try await step("Pasar una canción cuyo archivo la Mac no tiene") { try await missingFile() }
        try await step("Cortar la conexión y recuperarla") { try await cut() }
        try await step("Desvincular") { try await unlink() }
        _ = try await order("fin")
        link.stop()
        try check(foundMac, "el iPhone no encontró la Mac por Bonjour")
    }

    private func step(_ name: String, _ work: () async throws -> Void) async throws {
        let start = ContinuousClock.now
        do { try await work() } catch {
            report.append("- ❌ \(name)")
            throw error
        }
        report.append("- ✅ \(name) (\((ContinuousClock.now - start).components.seconds) s)")
    }

    // MARK: - Steps

    private func pair() async throws {
        let offer = try await order("ofrecer", seconds: 100)
        link.beginPairing()
        var service: DiscoveredPC?
        do {
            try await EcosystemWire.wait("Bonjour", seconds: 40) {
                service = services.sync.discoveredPCs.first { $0.serviceId == offer.serviceId && $0.kind == .mac && $0.supportsLink }
                return service != nil
            }
            foundMac = true
            report.append("- ✅ El iPhone encuentra la Mac por Bonjour")
        } catch {
            // The rest is still worth checking, but this part must not pass for verified.
            report.append("- ⚠️ Bonjour: el iPhone no encontró la Mac; se usó su dirección. El descubrimiento NO queda comprobado.")
            report.append("  - Permiso denegado: \(services.lanDiscovery.localNetworkDenied), buscando: \(services.lanDiscovery.isSearching), vistos: \(services.sync.discoveredPCs)")
            report.append("  - Sin filtros: \(await rawBrowse())")
            service = DiscoveredPC(serviceName: "Openfy", serviceId: try XCTUnwrap(offer.serviceId), name: "Mac",
                                   host: try XCTUnwrap(offer.host), port: try XCTUnwrap(offer.port),
                                   kind: .mac, supportsLink: true)
        }
        let mac = try XCTUnwrap(service)

        try await compare(mac)
        _ = try await order("rechazar")
        link.acceptPairing()
        try await EcosystemWire.wait("el rechazo de la Mac") {
            if case .failed = link.pairing { return true }
            return false
        }
        try check(link.peers.isEmpty, "un rechazo no debe vincular")

        try await compare(mac)
        _ = try await order("aceptar")
        link.acceptPairing()
        try await EcosystemWire.wait("vínculo aceptado", seconds: 60) {
            if case .failed(let reason) = link.pairing {
                throw EcosystemWire.Timeout(what: "vínculo aceptado: \(reason), \(services.sync.lastError ?? "sin detalle")")
            }
            return link.pairing == .done
        }
        link.endPairing()
        _ = try await order("cerrar-vinculo")
        try await connected()
    }

    /// Everything Bonjour shows and the address each service opens with, to tell a silent Mac from a rejected one.
    private func rawBrowse() async -> String {
        let browser = NWBrowser(for: .bonjour(type: SyncProtocol.serviceType, domain: "local."), using: NWParameters())
        browser.start(queue: .main)
        try? await Task.sleep(for: .seconds(4))
        var lines = ["estado \(browser.state)"]
        for result in browser.browseResults {
            let connection = NWConnection(to: result.endpoint, using: .tcp)
            connection.start(queue: .main)
            try? await Task.sleep(for: .seconds(2))
            lines.append("\(result.endpoint) \(connection.state) \(String(describing: connection.currentPath?.remoteEndpoint))")
            connection.cancel()
        }
        browser.cancel()
        return lines.joined(separator: " · ")
    }

    /// Both devices must show the same number.
    private func compare(_ mac: DiscoveredPC) async throws {
        link.cancelPairing()
        PhoneServices.shared.driver.pair(mac)
        var code: String?
        try await EcosystemWire.wait("número en el iPhone") {
            if case .compare(let value, _) = link.pairing { code = value }
            return code != nil
        }
        let other = try await order("comparar")
        try check(other.code == code, "números distintos: \(code ?? "-") y \(other.code ?? "-")")
    }

    private func firstCopy() async throws {
        await link.startImport(Set(ImportPart.allCases))
        try await onMac("primera copia", seconds: 90) {
            $0.files == Self.songs.sorted() && $0.favorites.contains("youtube:" + Self.favorite)
                && $0.playlists["Ecosistema"] == 2 && $0.style == "clay" && $0.firstBand == 3
        }
    }

    private func liveSync() async throws {
        let list = try services.library.createPlaylist(name: "En vivo")
        try services.library.addToPlaylist(id: list.id, song: Self.youtube(Self.favorite))
        try await onMac("playlist nueva del iPhone") { $0.playlists["En vivo"] == 1 }
        _ = try await order("favorita", Self.other)
        try await EcosystemWire.wait("favorita de la Mac en el iPhone", seconds: 30) {
            services.library.favoriteIds.contains("youtube:" + Self.other)
        }
        // An echo would duplicate or undo one of the two changes.
        try await Task.sleep(for: .seconds(3))
        let mac = try await order("estado")
        try check(Set(mac.favorites) == services.library.favoriteIds, "favoritas distintas en los dos equipos")
        try check(mac.playlists.count == services.library.playlists.count, "playlists distintas en los dos equipos")
    }

    private func pushToMac() async throws {
        let tracks = try Self.songs.map(track)
        player.play(tracks, startAt: 1)
        try await playing(Self.songs[1])
        player.seek(to: 20)
        try await EcosystemWire.wait("posición del iPhone") { player.songPosition > 20.5 }
        try await link.play(on: peer())
        let mac = try await onMac("la Mac suena") { $0.status == "playing" && $0.title == Self.songs[1] }
        try check(!player.isPlaying, "el iPhone debe pausarse")
        try check(mac.queue == 3, "la cola llegó con \(mac.queue) canciones")
        try check(abs(mac.position - player.songPosition) < 5, "la Mac siguió en \(mac.position) s y el iPhone quedó en \(player.songPosition) s")
    }

    private func controlMac() async throws {
        link.select(try peer())
        defer { link.select(nil) }
        try await command(.pause)
        try await onMac("pausa en la Mac") { $0.status == "paused" }
        try await EcosystemWire.wait("la pausa se ve en el iPhone") { link.remote?.status == .paused }
        try await command(.seek(40))
        try await onMac("posición en la Mac") { abs($0.position - 40) < 2 }
        try await command(.volume(0.3))
        try await onMac("volumen en la Mac") { abs(($0.volume ?? 1) - 0.3) < 0.01 }
        try await command(.play)
        try await command(.next)
        try await onMac("siguiente en la Mac") { $0.title == Self.songs[2] && $0.status == "playing" }
        try await EcosystemWire.wait("canción y cola de la Mac en el iPhone") {
            link.remote?.track?.title == Self.songs[2] && link.remoteQueue?.entries.count == 3
        }
        try check(!player.isPlaying, "el iPhone no debe sonar mientras controla")
    }

    private func pullToPhone() async throws {
        try await link.continueHere(from: peer())
        try await playing(Self.songs[2])
        try await onMac("la Mac se pausa") { $0.status != "playing" && $0.status != "loading" }
        try check(player.queue.count == 3, "la cola volvió con \(player.queue.count) canciones")
    }

    private func controlPhone() async throws {
        try await onMac("la Mac ve el iPhone") { $0.remoteStatus == "playing" && $0.remoteTitle == Self.songs[2] }
        _ = try await order("pausar-iphone")
        try await EcosystemWire.wait("pausa en el iPhone") { player.status == .paused }
        _ = try await order("reproducir-iphone")
        try await playing(Self.songs[2])
    }

    private func macDirects() async throws {
        _ = try await order("continuar-aqui")
        try await onMac("la Mac continúa") { $0.status == "playing" && $0.title == Self.songs[2] }
        try check(!player.isPlaying, "el iPhone debe pausarse")
        _ = try await order("pasar-al-iphone")
        try await playing(Self.songs[2])
        try await onMac("la Mac se pausa") { $0.status != "playing" && $0.status != "loading" }
    }

    private func missingFile() async throws {
        let name = "Ecosistema pendiente"
        try await importTone(name, hertz: 660)
        player.play([try track(name)], startAt: 0)
        try await playing(name)
        try await link.play(on: peer())
        try await onMac("la Mac reproduce el archivo del iPhone", seconds: 45) { $0.status == "playing" && $0.title == name }
        try check(!player.isPlaying, "el iPhone debe pausarse")
        try await onMac("el archivo completo queda en la Mac", seconds: 60) { $0.files.contains(name) }
        _ = try await order("pausar")
    }

    private func cut() async throws {
        let target = try peer()
        // The Mac stayed selected after the handoff: a song chosen now plays there, not on the phone.
        player.play([try track(Self.songs[1])], startAt: 0)
        try await onMac("la canción elegida en el iPhone suena en la Mac") { $0.status == "playing" && $0.title == Self.songs[1] }
        try check(!player.isPlaying, "el iPhone no debe sonar con la Mac elegida")
        _ = try await order("pausar")
        link.select(nil)
        player.play([try track(Self.songs[0])], startAt: 0)
        try await playing(Self.songs[0])
        _ = try await order("cortar")
        try await EcosystemWire.wait("el iPhone nota el corte", seconds: 60) { !link.peers.contains(where: \.canControl) }
        do {
            try await link.play(on: target)
            throw EcosystemWire.Timeout(what: "el traspaso sin conexión debía fallar")
        } catch let error as EcosystemWire.Timeout { throw error } catch {}
        try check(player.isPlaying, "un traspaso fallido no debe callar el iPhone")
        let list = try services.library.createPlaylist(name: "Sin conexión")
        try services.library.addToPlaylist(id: list.id, song: Self.youtube(Self.other))
        _ = try await order("volver")
        try await connected(seconds: 120)
        try await onMac("lo cambiado sin conexión llega", seconds: 60) { $0.playlists["Sin conexión"] == 1 }
        player.pause()
    }

    private func unlink() async throws {
        await link.unlink(try peer())
        try await EcosystemWire.wait("el iPhone olvida la Mac") { link.peers.isEmpty }
        let mac = try await order("estado")
        try check(mac.files.count == 4, "desvincular no debe borrar archivos")
    }

    // MARK: - Helpers

    private func seed() async throws {
        try check(services.library.songs.isEmpty, "el simulador debe empezar sin biblioteca")
        for (index, name) in Self.songs.enumerated() { try await importTone(name, hertz: 330 + Double(index) * 110) }
        try services.library.toggleFavorite(Self.youtube(Self.favorite))
        let list = try services.library.createPlaylist(name: "Ecosistema")
        try services.library.addToPlaylist(id: list.id, song: Self.youtube(Self.favorite))
        try services.library.addToPlaylist(id: list.id, songId: try record(Self.songs[0]).id)
        services.themeStore.select(style: .clay)
        EqualizerSettings.shared.setBand(0, db: 3)
    }

    /// Two minutes at 128 kbps pass the 1 MB part, so a copy needs more than one request.
    private func importTone(_ name: String, hertz: Double) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent(name + ".m4a")
        do {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000
            ])
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44_100))
            buffer.frameLength = buffer.frameCapacity
            let lane = try XCTUnwrap(buffer.floatChannelData)[0]
            // Noise over the tone keeps the encoder from shrinking the file.
            for i in 0..<44_100 { lane[i] = Float(0.05 * sin(Double(i) * hertz * 2 * .pi / 44_100)) + .random(in: -0.05...0.05) }
            for _ in 0..<120 { try file.write(from: buffer) }
        }
        let summary = await services.library.importFiles([url])
        try check(summary.imported == 1, "no se importó \(name): \(summary)")
    }

    private static func youtube(_ id: String) -> YouTubeSong {
        YouTubeSong(videoId: id, title: "Canción \(id)", artists: ["Prueba"], duration: 200)
    }

    private func record(_ title: String) throws -> SongRecord {
        guard let song = services.library.songs.first(where: { $0.title == title }) else {
            throw EcosystemWire.Timeout(what: "canción \(title) en el iPhone")
        }
        return song
    }

    private func track(_ title: String) throws -> Track { try XCTUnwrap(record(title).track) }

    private func peer() throws -> LinkPeer {
        guard let peer = link.peers.first(where: \.canControl) else { throw LinkFailure.unavailable }
        return peer
    }

    private func connected(seconds: Int = 45) async throws {
        try await EcosystemWire.wait("canal abierto en el iPhone", seconds: seconds) { link.peers.contains(where: \.canControl) }
        try await onMac("canal abierto en la Mac") { $0.online && $0.devices == 1 }
    }

    private func playing(_ title: String) async throws {
        try await EcosystemWire.wait("el iPhone suena con «\(title)»", seconds: 30) {
            player.status == .playing && player.current?.title == title
        }
    }

    private func command(_ value: RemoteCommand) async throws {
        // The queue revision of the Mac may be on its way: the app answers «staleQueue» and the person presses again.
        var result = CommandResult.staleQueue
        for _ in 0..<5 where result == .staleQueue {
            result = await link.send(value)
            if result == .staleQueue { try await Task.sleep(for: .milliseconds(300)) }
        }
        try check(result == .accepted, "la Mac respondió \(result) a \(value)")
    }

    private func check(_ condition: Bool, _ message: String) throws {
        struct Failure: LocalizedError {
            let errorDescription: String?
        }
        if !condition { throw Failure(errorDescription: message) }
    }

    @discardableResult
    private func onMac(_ what: String, seconds: Int = 30,
                       _ condition: (EcosystemWire.MacState) -> Bool) async throws -> EcosystemWire.MacState {
        var last = EcosystemWire.MacState()
        do {
            try await EcosystemWire.wait(what, seconds: seconds) {
                last = try await order("estado")
                return condition(last)
            }
        } catch { throw EcosystemWire.Timeout(what: "\(what). Mac: \(last)") }
        return last
    }

    @discardableResult
    private func order(_ name: String, _ value: String? = nil, seconds: Int = 60) async throws -> EcosystemWire.MacState {
        number += 1
        let current = number
        try EcosystemWire.write(EcosystemWire.Order(name: name, value: value),
                                to: folder.appendingPathComponent("orden-\(current).json"))
        var reply: EcosystemWire.Reply?
        try await EcosystemWire.wait("respuesta de la Mac a «\(name)»", seconds: seconds) {
            reply = EcosystemWire.read(EcosystemWire.Reply.self, from: folder.appendingPathComponent("respuesta-\(current).json"))
            return reply != nil
        }
        if let error = reply?.error { throw EcosystemWire.Timeout(what: "«\(name)» en la Mac: \(error)") }
        if let note = reply?.note { report.append("- ⚠️ \(note)") }
        return try XCTUnwrap(reply).mac
    }
}
#endif
