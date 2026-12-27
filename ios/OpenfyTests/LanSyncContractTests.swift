import Security
import XCTest
@testable import Openfy

/// Validates all applicable sections of tests/fixtures/lan-sync-contract.json,
/// the same fixture loaded by Vitest, xUnit, and Android JUnit.
final class LanSyncContractTests: XCTestCase {
    private struct ContractFixture: Decodable {
        struct Paths: Decodable {
            let pair: String
            let exchange: String
            let events: String
        }

        struct PairingCodeSection: Decodable {
            struct PairCase: Decodable {
                let input: String
                let output: String
            }
            let alphabet: String
            let length: Int
            let display: String
            let normalize: [PairCase]
            let format: [PairCase]
            let invalid: [String]
        }

        struct PinSection: Decodable {
            struct Case: Decodable {
                let spkiDerBase64: String
                let pin: String
            }
            let cases: [Case]
        }

        struct QrPayloadSection: Decodable {
            struct Parsed: Decodable {
                let v: Int
                let id: String
                let name: String
                let ips: [String]
                let port: Int
                let pin: String
                let code: String
            }
            struct ValidCase: Decodable {
                let text: String
                let parsed: Parsed
            }
            struct InvalidCase: Decodable {
                let reason: String
                let text: String
            }
            let valid: [ValidCase]
            let invalid: [InvalidCase]
        }

        struct ManualAddressSection: Decodable {
            struct ValidCase: Decodable {
                let input: String
                let host: String
                let port: Int
            }
            let valid: [ValidCase]
            let invalid: [String]
        }

        struct PortableEntrySection: Decodable {
            struct Track: Decodable {
                let id: String
                let hash: String
                let title: String
                let artist: String
                let album: String?
                let durationMs: Int64?
                let path: String?
                let uri: String?
            }
            struct ExpectedPortable: Decodable {
                let source: String
                let hash: String
                let title: String
                let artist: String
                let album: String?
                let durationMs: Int64?
            }
            struct Case: Decodable {
                let track: Track
                let portable: ExpectedPortable
                let key: String
            }
            let cases: [Case]
        }

        struct PreferencesSection: Decodable {
            struct Case: Decodable {
                let stored: SyncPreferences
                let incoming: SyncPreferences
                let result: SyncPreferences
            }
            let cases: [Case]
        }

        struct EventsSection: Decodable {
            let example: String
        }

        let version: Int
        let serviceType: String
        let preferredPort: Int
        let paths: Paths
        let pairingCode: PairingCodeSection
        let pin: PinSection
        let qrPayload: QrPayloadSection
        let manualAddress: ManualAddressSection
        let portableEntry: PortableEntrySection
        let preferences: PreferencesSection
        let events: EventsSection
    }

    private func loadContract() throws -> ContractFixture {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "lan-sync-contract", withExtension: "json", subdirectory: "fixtures")
        )
        return try JSONDecoder().decode(ContractFixture.self, from: Data(contentsOf: url))
    }

    func testConstantsAndPathsMatchContract() throws {
        let contract = try loadContract()
        XCTAssertEqual(SyncProtocol.version, contract.version)
        XCTAssertEqual(SyncProtocol.serviceType, contract.serviceType)
        XCTAssertEqual(SyncProtocol.preferredPort, contract.preferredPort)
        XCTAssertEqual(SyncProtocol.pairPath, contract.paths.pair)
        XCTAssertEqual(SyncProtocol.exchangePath, contract.paths.exchange)
        XCTAssertEqual(SyncProtocol.eventsPath, contract.paths.events)
    }

    func testPairingCodeRulesMatchContract() throws {
        let section = try loadContract().pairingCode
        XCTAssertEqual(PairingCode.alphabet, section.alphabet)
        XCTAssertEqual(PairingCode.length, section.length)

        for item in section.normalize {
            XCTAssertEqual(PairingCode.normalize(item.input), item.output, item.input)
            XCTAssertTrue(PairingCode.isValid(item.input), "Expected valid code for \(item.input)")
        }

        for item in section.format {
            XCTAssertEqual(PairingCode.format(item.input), item.output, item.input)
        }

        for invalid in section.invalid {
            XCTAssertFalse(PairingCode.isValid(invalid), "Expected invalid code for '\(invalid)'")
        }
    }

    func testSpkiPinAndEcP256ReconstructionMatchContract() throws {
        let section = try loadContract().pin
        XCTAssertFalse(section.cases.isEmpty)

        for item in section.cases {
            let spkiDer = try XCTUnwrap(Data(base64Encoded: item.spkiDerBase64))
            let computed = SpkiPin.compute(spkiDer: spkiDer)
            XCTAssertEqual(computed, item.pin)
            XCTAssertTrue(LanSyncValidation.isValidSpkiPin(computed))

            // Verify P-256 SPKI reconstruction from the raw 65-byte uncompressed EC point.
            XCTAssertEqual(spkiDer.count, 91)
            let rawPoint = spkiDer.suffix(65)
            let reconstructed = try XCTUnwrap(SpkiPin.spkiDer(ecP256RawPoint: Data(rawPoint)))
            XCTAssertEqual(reconstructed, spkiDer)
            XCTAssertEqual(SpkiPin.compute(spkiDer: reconstructed), item.pin)

            // Verify the Security.framework SecKey path with the exact fixture key.
            let attributes: [String: Any] = [
                kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
                kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
                kSecAttrKeySizeInBits as String: 256,
            ]
            var error: Unmanaged<CFError>?
            let secKey = try XCTUnwrap(SecKeyCreateWithData(Data(rawPoint) as CFData, attributes as CFDictionary, &error))
            let derFromSecKey = try XCTUnwrap(SpkiPin.spkiDer(from: secKey))
            XCTAssertEqual(derFromSecKey, spkiDer)
            XCTAssertEqual(SpkiPin.compute(spkiDer: derFromSecKey), item.pin)
        }

        // Verify RSA SPKI wrapping produces valid ASN.1 SEQUENCE + AlgorithmIdentifier + BIT STRING.
        let samplePkcs1 = Data([0x30, 0x05, 0x02, 0x01, 0x03, 0x05, 0x00])
        let rsaSpki = try XCTUnwrap(SpkiPin.spkiDer(rsaPkcs1Der: samplePkcs1))
        XCTAssertEqual(rsaSpki.first, 0x30)
        XCTAssertTrue(LanSyncValidation.isValidSpkiPin(SpkiPin.compute(spkiDer: rsaSpki)))
    }

    func testQrPayloadParsingMatchesAllValidAndInvalidCases() throws {
        let section = try loadContract().qrPayload

        for item in section.valid {
            let parsed = try XCTUnwrap(PairingPayload.parse(item.text), "Expected valid QR payload: \(item.text)")
            XCTAssertEqual(parsed.v, item.parsed.v)
            XCTAssertEqual(parsed.id, item.parsed.id)
            XCTAssertEqual(parsed.name, item.parsed.name)
            XCTAssertEqual(parsed.ips, item.parsed.ips)
            XCTAssertEqual(parsed.port, item.parsed.port)
            XCTAssertEqual(parsed.pin, item.parsed.pin)
            XCTAssertEqual(parsed.code, item.parsed.code)
        }

        for item in section.invalid {
            XCTAssertNil(PairingPayload.parse(item.text), "Expected nil for invalid QR (\(item.reason))")
        }
    }

    func testManualAddressParsingMatchesContract() throws {
        let section = try loadContract().manualAddress

        for item in section.valid {
            let parsed = ManualSyncAddress.parse(item.input)
            XCTAssertEqual(parsed, ManualSyncAddress(host: item.host, port: item.port), item.input)
        }

        for invalid in section.invalid {
            XCTAssertNil(ManualSyncAddress.parse(invalid), "Expected nil for invalid manual address '\(invalid)'")
        }
    }

    func testPortableEntryMatchesContract() throws {
        let section = try loadContract().portableEntry
        let encoder = JSONEncoder()

        for item in section.cases {
            let entry = try XCTUnwrap(
                PortableLocalEntry.fromLocalTrack(
                    hash: item.track.hash,
                    title: item.track.title,
                    artist: item.track.artist,
                    album: item.track.album,
                    durationMs: item.track.durationMs
                )
            )
            XCTAssertEqual(entry.trackKey, item.key)
            XCTAssertEqual(entry.source, item.portable.source)
            XCTAssertEqual(entry.hash, item.portable.hash)
            XCTAssertEqual(entry.title, item.portable.title)
            XCTAssertEqual(entry.artist, item.portable.artist)
            XCTAssertEqual(entry.album, item.portable.album)
            XCTAssertEqual(entry.durationMs, item.portable.durationMs)

            let encoded = try encoder.encode(entry)
            let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            XCTAssertNil(json["id"])
            XCTAssertNil(json["path"])
            XCTAssertNil(json["uri"])
            XCTAssertTrue(json.keys.contains("album"))
            XCTAssertTrue(json.keys.contains("durationMs"))
            if item.portable.album == nil {
                XCTAssertTrue(json["album"] is NSNull)
            }
            if item.portable.durationMs == nil {
                XCTAssertTrue(json["durationMs"] is NSNull)
            }
        }
    }

    func testPreferenceMergingMatchesContract() throws {
        let section = try loadContract().preferences
        for item in section.cases {
            XCTAssertEqual(SyncPreferences.merge(stored: item.stored, incoming: item.incoming), item.result)
        }
        XCTAssertEqual(SyncPreferences.nextTimestamp(now: 100, storedPreferencesUpdatedAt: 200), 201)
        XCTAssertEqual(SyncPreferences.nextTimestamp(now: 500, storedPreferencesUpdatedAt: 200), 500)
    }

    func testSseExampleMatchesParser() throws {
        let example = try loadContract().events.example
        var parser = SseEventParser()
        var dispatched: [(eventName: String?, data: String)] = []

        for rawLine in example.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : String(rawLine)
            if let frame = parser.feed(line: line) {
                dispatched.append(frame)
            }
        }

        XCTAssertEqual(dispatched.count, 1)
        let parsed = SyncEvents.parseSyncAvailable(eventName: dispatched[0].eventName, data: dispatched[0].data)
        XCTAssertTrue(parsed.isSyncAvailable)
        XCTAssertEqual(parsed.revision, 7)

        // Keep-alive comments must be ignored.
        XCTAssertNil(parser.feed(line: ": ping"))
        XCTAssertNil(parser.feed(line: ""))
    }
}
