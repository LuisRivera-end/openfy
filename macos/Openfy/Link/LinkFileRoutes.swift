import Foundation
import NIOCore
import NIOHTTP1
import UniformTypeIdentifiers

struct LinkFileRoutes: Sendable {
    let inbox: FileInbox

    static func number(_ text: Substring) -> Int64? {
        guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int64(text)
    }

    static func range(_ value: String?, size: Int64) throws -> Range<Int64> {
        guard size > 0 else { throw RouteError.range }
        guard let value else { return 0..<size }
        guard value.hasPrefix("bytes=") else { throw RouteError.range }
        let parts = value.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let left = parts.first, let right = parts.last else { throw RouteError.range }
        if left.isEmpty {
            guard let suffix = number(right), suffix > 0 else { throw RouteError.range }
            return max(0, size - suffix)..<size
        }
        guard let first = number(left), first < size else { throw RouteError.range }
        if right.isEmpty { return first..<size }
        guard let last = number(right), last >= first else { throw RouteError.range }
        return first..<(min(size - 1, last) + 1)
    }

    private func upload(_ headers: HTTPHeaders) throws -> FileInbox.Upload {
        guard headers["content-range"].count == 1, let range = headers.first(name: "content-range"),
              let text = headers.first(name: "content-length"), let length = Int(text) else { throw RouteError.range }
        return try .init(range, count: length)
    }

    func validatePut(hash: String, device: String, headers: HTTPHeaders) async throws {
        try await inbox.validate(hash, device: device, range: upload(headers))
    }

    func serve(_ route: LinkRoute, device: String, head: HTTPRequestHead, body: Data, channel: Channel) async throws {
        var headers = HTTPHeaders([("Cache-Control", "no-store"), ("Connection", "close")])
        var status = HTTPResponseStatus.ok
        var file: FileInbox.Source?
        var span: Range<Int64> = 0..<0
        switch route {
        case .put(let hash):
            let range = try upload(head.headers)
            try await inbox.put(hash, device: device, range: range, bytes: body)
            headers.add(name: "Upload-Offset", value: String(range.end))
        case .get(let hash), .head(let hash):
            guard let source = try await inbox.source(hash) else { throw RouteError.missing }
            headers.add(name: "Accept-Ranges", value: "bytes")
            let mime = UTType(filenameExtension: source.ext)?.preferredMIMEType ?? "application/octet-stream"
            headers.add(name: "Content-Type", value: mime)
            do {
                guard head.headers["range"].count <= 1 else { throw RouteError.range }
                let range = head.headers.first(name: "range")
                span = try Self.range(range, size: source.size)
                if range != nil {
                    status = .partialContent
                    headers.add(name: "Content-Range", value: "bytes \(span.lowerBound)-\(span.upperBound - 1)/\(source.size)")
                }
                if head.method == .GET { file = source }
            } catch {
                status = .init(statusCode: 416)
                headers.add(name: "Content-Range", value: "bytes */\(source.size)")
            }
        default: throw RouteError.missing
        }
        headers.add(name: "Content-Length", value: String(span.count))
        let response = HTTPResponseHead(version: .http1_1, status: status, headers: headers)
        do {
            try await channel.writeAndFlush(HTTPServerResponsePart.head(response)).get()
            if let file {
                var offset = span.lowerBound
                while offset < span.upperBound {
                    try Task.checkCancellation()
                    let next = offset + min(Int64(LinkLimits.chunk), span.upperBound - offset)
                    let block = try file.read(offset..<next)
                    let part = HTTPServerResponsePart.body(.byteBuffer(ByteBuffer(bytes: block)))
                    try await channel.writeAndFlush(part).get()
                    offset = next
                }
            }
            try await channel.writeAndFlush(HTTPServerResponsePart.end(nil)).get()
        } catch { /* A response has already started. Never append a JSON error to media. */ }
        channel.close(promise: nil)
    }
}
