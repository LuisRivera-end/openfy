import NIOCore
import NIOPosix
import NIOHTTP1
import NIOWebSocket
import NIOTransportServices
import NIOSSL
import X509
import Crypto
import GRDB
import ZIPFoundation

public enum Paquetes {
    public static func check() throws -> String {
        let queue = try DatabaseQueue()
        let version = try queue.read { try String.fetchOne($0, sql: "select sqlite_version()") ?? "" }
        _ = NIOSSLContext.self
        _ = Certificate.self
        _ = Archive.self
        _ = NIOTSEventLoopGroup.self
        return version + " " + String(describing: SHA256.hash(data: [UInt8]()))
    }
}
