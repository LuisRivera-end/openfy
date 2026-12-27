import XCTest
@testable import Openfy

/// Runs a fake provider bundle in the real JavaScriptCore runtime: no network.
final class ProviderRuntimeTests: XCTestCase {
    private static let iosPolyfills = """
    globalThis.navigator = { userAgent: 'Openfy iOS', platform: 'iOS' };
    const timers = new Map(); let nextTimer = 1;
    globalThis.setTimeout = (fn, ms = 0) => { const id = nextTimer++; timers.set(id, fn); __setTimeout(id, ms); return id; };
    globalThis.clearTimeout = id => { timers.delete(id); __clearTimeout(id); };
    globalThis.__fireTimer = id => { const fn = timers.get(id); timers.delete(id); if (fn) fn(); };
    """

    private static let bundle = """
    let calls = 0;
    globalThis.openfy = {
      probe: async () => ({ ok: true, calls: ++calls, agent: navigator.userAgent }),
      resolve: async p => { const e = new Error('Unavailable'); e.code = 'UNAVAILABLE'; e.statusCode = 422;
        e.details = { providerStatus: 'LOGIN_REQUIRED', accessReason: p.id === 'check' ? 'HUMAN_CHECK' : 'SIGN_IN' }; throw e; },
      search: async p => {
        if (p.query === 'fail') { const e = new Error('Sin resultados'); e.code = 'NOT_FOUND'; e.statusCode = 404; throw e; }
        if (p.query === 'hang') return new Promise(() => {});
        if (p.query === 'wait') { await new Promise(r => setTimeout(r, 20)); return { songs: [], nextCursor: 'later' }; }
        return { songs: [{ videoId: 'abcdefghijk', title: p.query, artists: ['A'], album: null, artwork: null, duration: 1 }], nextCursor: null };
      },
      artist: async () => ({ sha: __sha1('abc'), uuid: __uuid(), random: JSON.parse(__random(4)).length, b64: __base64('\\u00ff', true), bytes: __bytes64([1, 2, 255]) }),
      album: async () => JSON.parse(await __http(JSON.stringify({ url: 'http://example.com/' }))),
      lyrics: async () => __decipher('return 1 + 1', '{}'),
    };
    """

    private func makeRuntime(timeout: TimeInterval = 60) -> ProviderRuntime {
        ProviderRuntime(sources: { ProviderSources(polyfills: "", iosPolyfills: Self.iosPolyfills, bundle: Self.bundle) },
                        callTimeout: timeout,
                        http: { serialized in try await ProviderHTTP.shared.perform(serialized) },
                        decipher: { source, env in try await DecipherSandbox.evaluate(source: source, env: env) })
    }

    // iOS also allows searchSuggestions (owner-approved 2026-12-13); Android does not call it yet.
    func testAllowListMatchesAndroid() {
        XCTAssertEqual(ProviderRuntime.allowedMethods, [
            "probe", "probeAudio", "search", "searchSuggestions", "resolve", "artist", "album", "artistSongs", "artistReleases", "lyrics",
            "recommendations", "spotifyMatch", "recognizeMatch", "searchVideos", "artistVideos", "resolveMusicVideo", "resolveVideo", "prepareVideo",
        ])
        let runtime = makeRuntime()
        XCTAssertEqual(runtime.defaultTimeout(for: "search"), 60)
        XCTAssertEqual(runtime.defaultTimeout(for: "resolveMusicVideo"), 15)
    }

    func testCallsReturnTheValueAndReuseTheVM() async throws {
        let runtime = makeRuntime()
        try await runtime.warm()
        let first = try JSONSerialization.jsonObject(with: try await runtime.call("probe")) as? [String: Any]
        let second = try JSONSerialization.jsonObject(with: try await runtime.call("probe")) as? [String: Any]
        XCTAssertEqual(first?["agent"] as? String, "Openfy iOS")
        XCTAssertEqual(first?["calls"] as? Int, 1)
        XCTAssertEqual(second?["calls"] as? Int, 2)
        let page = try await runtime.call("search", params: ["query": "hola"], as: SongPage.self)
        XCTAssertEqual(page.songs.first?.title, "hola")
    }

    func testTimersAreDrivenByTheHost() async throws {
        let page = try await makeRuntime().call("search", params: ["query": "wait"], as: SongPage.self)
        XCTAssertEqual(page.nextCursor, "later")
    }

    func testDistinguishesChallengeFromGenericLogin() async {
        let runtime = makeRuntime()
        for (id, expected, reason) in [("check", "HUMAN_CHECK", "HUMAN_CHECK"), ("other", "LOGIN_REQUIRED", "SIGN_IN")] {
            do {
                _ = try await runtime.call("resolve", params: ["id": id])
                XCTFail("Expected denial")
            } catch {
                XCTAssertEqual(error as? ProviderError, .provider(
                    code: expected, message: "Unavailable", statusCode: 422, availability: "LOGIN_REQUIRED", accessReason: reason))
                XCTAssertEqual(PlaybackFailureKind(error), .access)
            }
        }
    }

    func testProviderErrorsKeepCodeAndStatus() async {
        do {
            _ = try await makeRuntime().call("search", params: ["query": "fail"])
            XCTFail("expected a provider error")
        } catch {
            XCTAssertEqual(error as? ProviderError, .provider(code: "NOT_FOUND", message: "Sin resultados", statusCode: 404))
        }
    }

    func testMethodsOutsideTheAllowListAreRejected() async {
        do {
            _ = try await makeRuntime().call("constructor")
            XCTFail("expected a rejection")
        } catch {
            XCTAssertEqual(error as? ProviderError, .methodNotAllowed("constructor"))
        }
    }

    func testTimeoutDiscardsTheVMAndTheNextCallStartsFresh() async throws {
        let runtime = makeRuntime(timeout: 0.3)
        do {
            _ = try await runtime.call("search", params: ["query": "hang"])
            XCTFail("expected a timeout")
        } catch {
            XCTAssertEqual(error as? ProviderError, .timeout(method: "search"))
            XCTAssertEqual(error.localizedDescription, "El catálogo tardó demasiado en responder. Reintenta.")
        }
        let probe = try JSONSerialization.jsonObject(with: try await runtime.call("probe")) as? [String: Any]
        XCTAssertEqual(probe?["calls"] as? Int, 1, "a fresh VM restarts the bundle state")
    }

    func testHostFunctionsMatchTheAndroidHost() async throws {
        let value = try JSONSerialization.jsonObject(with: try await makeRuntime().call("artist")) as? [String: Any]
        XCTAssertEqual(value?["sha"] as? String, "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual((value?["uuid"] as? String)?.count, 36)
        XCTAssertEqual(value?["random"] as? Int, 4)
        XCTAssertEqual(value?["b64"] as? String, "/w==")
        XCTAssertEqual(value?["bytes"] as? String, "AQL/")
    }

    func testHTTPHostRejectsNonYouTubeHosts() async {
        do {
            _ = try await makeRuntime().call("album")
            XCTFail("expected a rejection")
        } catch let ProviderError.provider(_, message, _, _, _) {
            XCTAssertEqual(message, "Provider host rejected")
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testDecipherHostRunsTheSandbox() async throws {
        let data = try await makeRuntime().call("lyrics")
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #""2""#)
    }
}
