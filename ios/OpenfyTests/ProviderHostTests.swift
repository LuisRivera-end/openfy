import XCTest
@testable import Openfy

final class ProviderHostTests: XCTestCase {
    func testOnlyHTTPSYouTubeHostsOnTheDefaultPortAreAllowed() {
        let allowed = [
            "https://music.youtube.com/youtubei/v1/search",
            "https://youtube.com/",
            "https://youtubei.googleapis.com/youtubei/v1/player",
            "https://rr1---sn-abc.googlevideo.com/videoplayback?id=1",
            "https://i.ytimg.com/vi/RGXHqQR9XrQ/hqdefault.jpg",
            "https://yt3.ggpht.com/a=s120",
            "https://lh3.googleusercontent.com/a=w120-h120",
        ]
        for address in allowed { XCTAssertTrue(ProviderHTTP.isAllowed(URL(string: address)), address) }
        let rejected = [
            "http://music.youtube.com/",
            "https://music.youtube.com:8443/",
            "https://user:pass@music.youtube.com/",
            "https://notyoutube.com/",
            "https://youtube.com.evil.example/",
            "https://example.com/?u=youtube.com",
            "ftp://youtube.com/",
        ]
        for address in rejected { XCTAssertFalse(ProviderHTTP.isAllowed(URL(string: address)), address) }
        XCTAssertFalse(ProviderHTTP.isAllowed(nil))
    }

    func testResponseBodiesAreCappedAt16MiB() throws {
        var buffer = ProviderHTTP.BoundedBuffer(limit: ProviderHTTP.responseLimit)
        XCTAssertEqual(ProviderHTTP.responseLimit, 16 * 1024 * 1024)
        try buffer.append(Data(count: ProviderHTTP.responseLimit - 1))
        try buffer.append(Data(count: 1))
        XCTAssertThrowsError(try buffer.append(Data(count: 1))) { error in
            XCTAssertEqual(error as? ProviderHTTPError, .tooLarge)
            XCTAssertEqual(error.localizedDescription, "Provider response exceeds metadata limit")
        }
    }

    func testRejectedHostsFailBeforeAnyRequest() async {
        do {
            _ = try await ProviderHTTP.shared.perform(#"{"url":"http://music.youtube.com/","method":"GET"}"#)
            XCTFail("http: must be rejected")
        } catch {
            XCTAssertEqual(error as? ProviderHTTPError, .hostRejected)
        }
    }

    func testHostEncodingsMatchTheAndroidHost() {
        XCTAssertEqual(HostEncoding.latin1Base64("\u{ff}A", encode: true), "/0E=")
        XCTAssertEqual(HostEncoding.latin1Base64("/0E=", encode: false), "\u{ff}A")
        XCTAssertEqual(HostEncoding.utf8Base64("ñ", encode: true), "w7E=")
        XCTAssertEqual(HostEncoding.utf8Base64("w7E=", encode: false), "ñ")
    }

    // MARK: - Decipher sandbox

    func testDecipherEvaluatesWithTheInjectedEnvironment() async throws {
        let result = try await DecipherSandbox.evaluate(source: "return n.split('').reverse().join('') + suffix", env: #"{"n":"abc","suffix":"!"}"#)
        XCTAssertEqual(result, #""cba!""#)
    }

    func testDecipherReportsScriptErrors() async {
        do {
            _ = try await DecipherSandbox.evaluate(source: "throw new Error('boom')", env: "{}")
            XCTFail("expected an error")
        } catch let DecipherError.failed(message) {
            XCTAssertTrue(message.contains("boom"), message)
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testDecipherHasNoHostAccess() async throws {
        let result = try await DecipherSandbox.evaluate(source: "return [typeof fetch, typeof __http, typeof require, typeof XMLHttpRequest].join(',')", env: "{}")
        XCTAssertEqual(result, #""undefined,undefined,undefined,undefined""#)
    }

    func testAnInfiniteLoopStopsWithinTheHardLimit() async {
        let started = Date()
        do {
            _ = try await DecipherSandbox.evaluate(source: "for(;;){}", env: "{}")
            XCTFail("expected a timeout")
        } catch {
            XCTAssertEqual(error as? DecipherError, .timeout)
        }
        XCTAssertLessThanOrEqual(Date().timeIntervalSince(started), 1.6)
    }
}
