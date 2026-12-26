import SwiftUI
import Network
import Security
import NIOCore
import NIOHTTP1
import NIOSSL
import NIOTransportServices
import Crypto
import X509
import SwiftASN1

@main
struct SondaRedApp: App {
    var body: some Scene {
        WindowGroup {
            Text("Network probe").frame(width: 400, height: 200).onAppear { Server.shared.start() }
        }
    }
}

final class Server {
    static let shared = Server()
    private var keep: [Any] = []
    private let queue = DispatchQueue(label: "server")
    private var folder = URL(fileURLWithPath: "/tmp/sonda-red")

    func log(_ text: String) {
        let url = folder.appendingPathComponent("server.log")
        queue.async {
            let line = Data("SONDA SRV \(text)\n".utf8)
            if let handle = try? FileHandle(forWritingTo: url) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: line)
                try? handle.close()
            } else {
                try? line.write(to: url)
            }
        }
    }

    func start() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        startPlain()
        startSecureNetwork()
        do { try startNIO() } catch { log("nio failed \(error)") }
        browse()
    }

    private func serve(_ listener: NWListener, name: String, greeting: String) {
        listener.stateUpdateHandler = { [weak self] in self?.log("\(name) state \($0)") }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.log("\(name) connection")
            connection.start(queue: self.queue)
            connection.send(content: Data(greeting.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
        listener.start(queue: queue)
        keep.append(listener)
    }

    private func startPlain() {
        do {
            let parameters = NWParameters.tcp
            parameters.includePeerToPeer = true
            let listener = try NWListener(using: parameters, on: 47001)
            listener.service = NWListener.Service(name: "Openfy sonda", type: "_openfy._tcp", txtRecord: NWTXTRecord(["v": "1", "os": "mac"]))
            listener.serviceRegistrationUpdateHandler = { [weak self] in self?.log("bonjour \($0)") }
            serve(listener, name: "tcp", greeting: "hello tcp")
        } catch { log("tcp failed \(error)") }
    }

    /// Network.framework TLS needs a SecIdentity; this is the import path the design wants to avoid.
    private func startSecureNetwork() {
        do {
            let data = try Data(contentsOf: folder.appendingPathComponent("identity.p12"))
            var items: CFArray?
            let status = SecPKCS12Import(data as CFData, [kSecImportExportPassphrase as String: "probe"] as CFDictionary, &items)
            log("pkcs12 import status \(status)")
            guard let first = (items as? [[String: Any]])?.first, let raw = first[kSecImportItemIdentity as String] else { return }
            let options = NWProtocolTLS.Options()
            sec_protocol_options_set_local_identity(options.securityProtocolOptions, sec_identity_create(raw as! SecIdentity)!)
            serve(try NWListener(using: NWParameters(tls: options), on: 47002), name: "nwtls", greeting: "hello nwtls")
        } catch { log("nwtls failed \(error)") }
    }

    private func startNIO() throws {
        let key = P256.Signing.PrivateKey()
        let signer = Certificate.PrivateKey(key)
        let name = try DistinguishedName { CommonName("Openfy probe") }
        let certificate = try Certificate(
            version: .v3, serialNumber: Certificate.SerialNumber(), publicKey: signer.publicKey,
            notValidBefore: Date().addingTimeInterval(-3600), notValidAfter: Date().addingTimeInterval(86400 * 365),
            issuer: name, subject: name, signatureAlgorithm: .ecdsaWithSHA256,
            extensions: Certificate.Extensions(), issuerPrivateKey: signer)
        let certificateFile = folder.appendingPathComponent("nio-cert.pem").path
        let keyFile = folder.appendingPathComponent("nio-key.pem").path
        try certificate.serializeAsPEM().pemString.write(toFile: certificateFile, atomically: true, encoding: .utf8)
        try key.pemRepresentation.write(toFile: keyFile, atomically: true, encoding: .utf8)
        let pin = Data(SHA256.hash(data: key.publicKey.x963Representation)).base64EncodedString()
        try pin.write(to: folder.appendingPathComponent("pin.txt"), atomically: true, encoding: .utf8)
        var configuration = TLSConfiguration.makeServerConfiguration(
            certificateChain: try NIOSSLCertificate.fromPEMFile(certificateFile).map { .certificate($0) },
            privateKey: .privateKey(try NIOSSLPrivateKey(file: keyFile, format: .pem)))
        configuration.minimumTLSVersion = .tlsv12
        let context = try NIOSSLContext(configuration: configuration)
        let group = NIOTSEventLoopGroup(loopCount: 1)
        let channel = try NIOTSListenerBootstrap(group: group)
            .serverChannelOption(NIOTSChannelOptions.enablePeerToPeer, value: true)
            .childChannelInitializer { child in
                child.eventLoop.makeCompletedFuture {
                    try child.pipeline.syncOperations.addHandler(NIOSSLServerHandler(context: context))
                    try child.pipeline.syncOperations.configureHTTPServerPipeline()
                    try child.pipeline.syncOperations.addHandler(Hello())
                }
            }
            .bind(host: "0.0.0.0", port: 47003).wait()
        keep.append(contentsOf: [group, channel] as [Any])
        log("nio listening \(String(describing: channel.localAddress))")
    }

    private func browse() {
        let browser = NWBrowser(for: .bonjour(type: "_openfy._tcp", domain: nil), using: .tcp)
        browser.stateUpdateHandler = { [weak self] in self?.log("browser state \($0)") }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.log("browser results \(results.map { "\($0.endpoint)" })")
        }
        browser.start(queue: queue)
        keep.append(browser)
    }
}

final class Hello: ChannelInboundHandler {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        guard case .end = unwrapInboundIn(data) else { return }
        Server.shared.log("nio request")
        let body = context.channel.allocator.buffer(string: "hello nio")
        let head = HTTPResponseHead(version: .http1_1, status: .ok, headers: ["content-length": "\(body.readableBytes)"])
        context.write(wrapOutboundOut(.head(head)), promise: nil)
        context.write(wrapOutboundOut(.body(.byteBuffer(body))), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
    }
}
