import Foundation
import OpenfyRecognition

struct RecognizedTrack: Equatable, Sendable {
    let title: String
    let artist: String
    let album: String?
    let isrc: String?
    let durationMs: Int?

    var query: String { "\(title) \(artist)" }

    static func parse(_ data: Data) throws -> Self? {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw RecognitionError.service
        }
        guard let track = json["track"] as? [String: Any] else {
            if let matches = json["matches"] as? [Any], matches.isEmpty { return nil }
            throw RecognitionError.service
        }
        func field(_ name: String) -> String? {
            guard let value = (track[name] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty, value.count <= 512 else { return nil }
            return value
        }
        guard let title = field("title"), let artist = field("subtitle") else { throw RecognitionError.service }
        let album = (track["sections"] as? [[String: Any]])?
            .flatMap { $0["metadata"] as? [[String: String]] ?? [] }
            .first { $0["title"] == "Album" }?["text"]
        return Self(title: title, artist: artist, album: album.map { String($0.prefix(512)) },
                    isrc: field("isrc"), durationMs: track["durationMs"] as? Int)
    }
}

enum RecognitionError: Error { case microphone, service, limit }

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum RecognitionClient {
    static func signature(_ input: [Int16]) throws -> String {
        try input.withUnsafeBufferPointer { samples in
            guard let base = samples.baseAddress, let result = openfy_signature(base, samples.count) else {
                throw RecognitionError.microphone
            }
            defer { openfy_signature_free(result) }
            return String(cString: result)
        }
    }

    static func request(_ input: [Int16], installation: UUID, timestamp: Int64) throws -> URLRequest {
        let path = "https://amp.shazam.com/discovery/v5/en/US/android/-/tag/\(installation.uuidString)/\(UUID().uuidString)"
        let query = "?sync=true&webv3=true&sampling=true&connected=&shazamapiversion=v3&sharehub=true&video=v3"
        guard let url = URL(string: path + query) else { throw RecognitionError.service }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        request.setValue("Openfy/\(version) (iOS)", forHTTPHeaderField: "User-Agent")
        let fingerprint: [String: Any] = ["uri": try signature(input), "samplems": input.count / 16, "timestamp": timestamp]
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "signature": fingerprint, "timestamp": timestamp, "timezone": TimeZone.current.identifier
        ] as [String: Any])
        return request
    }

    static func identify(_ samples: [Int16]) async throws -> RecognizedTrack? {
        try Task.checkCancellation()
        let key = "openfy.recognition.installation"
        let id = UserDefaults.standard.string(forKey: key).flatMap(UUID.init(uuidString:)) ?? UUID()
        UserDefaults.standard.set(id.uuidString, forKey: key)
        let request = try request(samples, installation: id, timestamp: Int64(Date().timeIntervalSince1970 * 1000))
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForResource = 10
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        try Task.checkCancellation()
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw RecognitionError.service }
        if http.statusCode == 429 { throw RecognitionError.limit }
        guard http.statusCode == 200, response.expectedContentLength <= 1_048_576 else { throw RecognitionError.service }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 1_048_576 else { throw RecognitionError.service }
            data.append(byte)
        }
        return try RecognizedTrack.parse(data)
    }
}
