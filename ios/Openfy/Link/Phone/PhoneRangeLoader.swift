import AVFoundation
import Foundation
import UniformTypeIdentifiers

enum PhoneFileHTTP {
    static func request(_ link: SyncLink, hash: String, method: String) throws -> URLRequest {
        guard link.kind == .mac, PairURL.isPrivate(link.host), LanSyncValidation.isValidPort(link.port),
              LanSyncValidation.isValidSpkiPin(link.pin), LinkLimits.hash(hash),
              let url = URL(string: "https://\(link.host):\(link.port)/api/link/v1/files/\(hash)")
        else { throw LinkFailure.invalid }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer " + link.token, forHTTPHeaderField: "Authorization")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        return request
    }

    static func range(_ start: Int64, _ length: Int, total: Int64) throws -> String {
        guard length > 0, length <= LinkLimits.chunk, start >= 0, total > start,
              SyncValidation.safe.contains(total), Int64(length) <= total - start else { throw LinkFailure.invalid }
        return "bytes \(start)-\(start + Int64(length) - 1)/\(total)"
    }
}

/// The asset receives an opaque local URL. Only this delegate can attach a credential to a request.
final class PhoneRangeLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private let link: SyncLink
    private let queue = DispatchQueue(label: "app.openfy.link.range")
    private let lock = NSLock()
    private var closed = false
    private var suspended = false
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(link: SyncLink) { self.link = link }

    func asset(_ hash: String) -> AVURLAsset? {
        guard LinkLimits.hash(hash), !lock.withLock({ closed }),
              let url = URL(string: "openfy-range://\(hash)/audio") else { return nil }
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        guard let hash = request.request.url?.host, LinkLimits.hash(hash) else { return false }
        let key = ObjectIdentifier(request)
        return lock.withLock {
            guard !closed, !suspended, tasks.count < 8, tasks[key] == nil else { return false }
            tasks[key] = Task { [weak self] in
                guard let self else { return }
                defer { _ = self.lock.withLock { self.tasks.removeValue(forKey: key) } }
                do {
                    try await self.serve(request, hash: hash)
                    self.queue.sync { if !request.isCancelled { request.finishLoading() } }
                } catch {
                    self.queue.sync { if !request.isCancelled { request.finishLoading(with: LinkFailure.fileOnOtherDevice) } }
                }
            }
            return true
        }
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        lock.withLock { tasks.removeValue(forKey: ObjectIdentifier(request)) }?.cancel()
    }

    private func serve(_ request: AVAssetResourceLoadingRequest, hash: String) async throws {
        try Task.checkCancellation()
        let session = PinnedSession(expectedPin: link.pin)
        defer { session.invalidate() }
        let head = try PhoneFileHTTP.request(link, hash: hash, method: "HEAD")
        let (_, info) = try await session.read(head, limit: 0)
        guard info.statusCode == 200, let value = info.value(forHTTPHeaderField: "Content-Length"),
              let size = Int64(value), size > 0, SyncValidation.safe.contains(size) else { throw LinkFailure.invalid }
        let type = info.mimeType.flatMap { UTType(mimeType: $0) } ?? .mpeg4Audio
        try queue.sync {
            guard !request.isCancelled else { throw CancellationError() }
            request.contentInformationRequest?.contentLength = size
            request.contentInformationRequest?.contentType = type.identifier
            request.contentInformationRequest?.isByteRangeAccessSupported = true
        }
        guard let read = request.dataRequest else { return }
        var offset = read.currentOffset
        guard read.requestedOffset >= 0, offset >= read.requestedOffset, offset <= size, read.requestedLength >= 0
        else { throw LinkFailure.invalid }
        let end = read.requestsAllDataToEndOfResource ? size
            : read.requestedOffset + min(size - read.requestedOffset, Int64(read.requestedLength))
        while offset < end {
            try Task.checkCancellation()
            let count = Int(min(end - offset, Int64(LinkLimits.chunk)))
            var get = try PhoneFileHTTP.request(link, hash: hash, method: "GET")
            get.setValue("bytes=\(offset)-\(offset + Int64(count) - 1)", forHTTPHeaderField: "Range")
            let (data, response) = try await session.read(get, limit: count)
            let expected = try PhoneFileHTTP.range(offset, count, total: size)
            guard response.statusCode == 206, response.value(forHTTPHeaderField: "Content-Range") == expected,
                  data.count == count else { throw LinkFailure.invalid }
            try queue.sync {
                guard !request.isCancelled, !Task.isCancelled else { throw CancellationError() }
                read.respond(with: data)
            }
            offset += Int64(count)
        }
    }

    func resume() { lock.withLock { suspended = false } }
    func suspend() { cancelRequests(permanent: false) }
    func close() { cancelRequests(permanent: true) }

    private func cancelRequests(permanent: Bool) {
        let pending = lock.withLock {
            if permanent { closed = true }
            suspended = true
            defer { tasks.removeAll() }
            return Array(tasks.values)
        }
        for task in pending { task.cancel() }
    }

    deinit { close() }
}
