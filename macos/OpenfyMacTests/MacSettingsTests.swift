import AppKit
import Combine
import ServiceManagement
import SwiftUI
import XCTest
@testable import Openfy

private struct SurfaceIdentityProbe: NSViewRepresentable {
    let onMake: @MainActor () -> Void

    func makeNSView(context: Context) -> NSView {
        onMake()
        return NSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

@MainActor
private final class MockLoginItemController: LoginItemControlling {
    var status: SMAppService.Status = .notRegistered
    var shouldThrow = false
    var registerCalls = 0
    var unregisterCalls = 0
    var openSettingsCalls = 0

    func register() throws {
        registerCalls += 1
        if shouldThrow { throw NSError(domain: "test", code: 1) }
        status = .enabled
    }

    func unregister() throws {
        unregisterCalls += 1
        if shouldThrow { throw NSError(domain: "test", code: 2) }
        status = .notRegistered
    }

    func openSystemSettings() {
        openSettingsCalls += 1
    }
}

@MainActor
final class MacSettingsTests: XCTestCase {
    func testSidebarCoversEverySettingsPageOnceWithShortNonTruncatedLabels() {
        let grouped = SettingsSidebarGroup.all.flatMap(\.pages)
        XCTAssertEqual(Set(grouped), Set(SettingsPage.allCases))
        XCTAssertEqual(grouped.count, SettingsPage.allCases.count)

        for page in SettingsPage.allCases {
            let label = page.sidebarTitleKey
            XCTAssertFalse(label.isEmpty, "Empty sidebar title for \(page)")
            XCTAssertLessThanOrEqual(label.count, 18, "Sidebar label too long for compact width: \(label)")
            XCTAssertFalse(label.contains("F0"), "Internal feature ID leaked into UI: \(label)")
            XCTAssertFalse(label.contains("SMAppService"), "Internal API leaked into UI: \(label)")
        }
    }

    func testMacPreferenceKeysMatchBlockC3Contract() {
        XCTAssertEqual(MacPreferenceKeys.menuBar, "openfy.mac.menuBar")
        XCTAssertEqual(MacPreferenceKeys.discord, "openfy.mac.discord")
        XCTAssertEqual(MacPreferenceKeys.miniOnTop, "openfy.mac.miniOnTop")
    }

    func testShortcutsGuideUsesMacModifiersAndSupportsCustomEntries() {
        let guide = ShortcutsPage.defaultMacGuide
        XCTAssertGreaterThanOrEqual(guide.count, 15)
        XCTAssertTrue(guide.contains { $0.keys.contains("⌘→") })
        XCTAssertTrue(guide.contains { $0.keys.contains("⌘K") })
        XCTAssertTrue(guide.contains { $0.keys.contains("⌥⌘M") })
        XCTAssertFalse(guide.contains { $0.keys.contains("Ctrl") })

        let custom = [ShortcutGuideEntry(keys: "⌘T", label: "Acción de prueba", group: .windows)]
        let host = NSHostingView(rootView: ShortcutsPage(entries: custom))
        let window = MacTestHost.show(host, size: CGSize(width: 780, height: 560))
        defer { MacTestHost.close(window) }
        XCTAssertGreaterThan(host.fittingSize.height, 0)
    }

    func testDevicesPairingOfferEncodesIPhoneURIAndAndroidJSONAndRendersQR() throws {
        let pin = String(repeating: "A", count: 42) + "A="
        let payload = PairingPayload(
            v: SyncProtocol.version,
            id: "12345678-1234-4123-8123-1234567890ab",
            name: "MacBook Pro",
            ips: ["192.168.1.24"],
            port: SyncProtocol.preferredPort,
            pin: pin,
            code: "K7M4P9X2"
        )
        let now = Date(timeIntervalSince1970: 1_798_329_600)
        let expires = now.addingTimeInterval(272)

        let offer = try XCTUnwrap(DevicesPairingOffer.make(
            from: payload,
            expiresAt: expires,
            serviceName: "Openfy MacBook Pro._openfy._tcp"
        ))

        XCTAssertEqual(offer.code, "K7M4-P9X2")
        XCTAssertEqual(offer.formattedCountdown(at: now), "4:32")
        XCTAssertEqual(offer.formattedCountdown(at: expires.addingTimeInterval(5)), "0:00")

        // Android QR carries the exact JSON accepted by PairingPayload.parse.
        XCTAssertEqual(PairingPayload.parse(offer.androidJSON), payload)

        // iPhone QR carries openfy://pair?d=<base64url> decoding back to the same JSON payload.
        XCTAssertTrue(offer.iphoneURI.hasPrefix("openfy://pair?d="))
        let encoded = String(offer.iphoneURI.dropFirst("openfy://pair?d=".count))
        var base64 = encoded
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder != 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        let decodedData = try XCTUnwrap(Data(base64Encoded: base64))
        let decodedString = try XCTUnwrap(String(data: decodedData, encoding: .utf8))
        XCTAssertEqual(PairingPayload.parse(decodedString), payload)

        // Both QR payloads render valid non-empty images.
        let iphoneQR = DevicesQRRenderer.makeImage(from: offer.qrContent(for: .iphone))
        let androidQR = DevicesQRRenderer.makeImage(from: offer.qrContent(for: .android))
        XCTAssertNotNil(iphoneQR)
        XCTAssertNotNil(androidQR)
        XCTAssertGreaterThan(iphoneQR?.size.width ?? 0, 0)
        XCTAssertGreaterThan(androidQR?.size.width ?? 0, 0)
    }

    func testDevicesPageFormattingAndLinkModelPairingStates() async {
        XCTAssertEqual(DevicesPage.formatSixDigitCode("482917"), "482 917")
        XCTAssertEqual(DevicesPage.formatCodeInput("k7m4p9x2"), "K7M4-P9X2")
        let transfer = TransferProgress(part: .localFiles, completed: 3, total: 10, bytes: 1024, totalBytes: 4096)
        XCTAssertEqual(DevicesPage.transferDetail(transfer, locale: Locale(identifier: "es")), "3 de 10 · 1 KB de 4 KB")
        XCTAssertEqual(DevicesPage.transferDetail(transfer, locale: Locale(identifier: "en")), "3 of 10 · 1 KB of 4 KB")
        for failure in [LinkFailure.invalid, .limit, .unavailable, .rejected, .suspended, .staleQueue, .fileOnOtherDevice, .noSpace] {
            XCTAssertFalse(DevicesPage.linkFailureMessage(failure).isEmpty)
        }

        let driver = SimulatedLinkDriver()
        let link = LinkModel(driver: driver)
        link.start()
        defer { link.stop() }

        XCTAssertEqual(link.pairing, .idle)
        driver.onEvent?(.pairing(.compare(code: "482917", name: "iPhone de prueba")))
        XCTAssertEqual(link.pairing, .compare(code: "482917", name: "iPhone de prueba"))

        link.acceptPairing()
        XCTAssertEqual(link.pairing, .done)

        driver.onEvent?(.pairing(.compare(code: "111222", name: "iPhone de prueba")))
        link.rejectPairing()
        XCTAssertEqual(link.pairing, .failed(.rejected))

        link.cancelPairing()
        XCTAssertEqual(link.pairing, .idle)

        await link.startImport([.favorites, .playlists])
        XCTAssertNotNil(link.transfer)
        link.cancelImport()
        XCTAssertNil(link.transfer)

        if let peer = link.peers.first {
            let before = link.peers.count
            await link.unlink(peer)
            XCTAssertEqual(link.peers.count, before - 1)
        }
    }

    func testDownloadsClearConfirmationMentionsThisMacNotIPhone() {
        let singular = DownloadsSettingsPage.clearConfirmationMessage(count: 1, locale: Locale(identifier: "es-MX"))
        let plural = DownloadsSettingsPage.clearConfirmationMessage(count: 4, locale: Locale(identifier: "es-MX"))
        XCTAssertTrue(singular.contains("esta Mac"))
        XCTAssertTrue(plural.contains("esta Mac"))
        XCTAssertFalse(singular.contains("iPhone"))
        XCTAssertFalse(plural.contains("iPhone"))
    }

    func testSpotifyFolderPackagerReadsLibraryAndPlaylists() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-spotify-folder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let libraryJSON = """
        {"tracks":[{"artist":"Estación Sur","album":"Noche","track":"Horizonte","uri":"spotify:track:1234567890abcdef"}]}
        """
        let playlistJSON = """
        {"playlists":[{"name":"Ruta Nocturna","items":[{"track":{"trackName":"Horizonte","artistName":"Estación Sur","trackUri":"spotify:track:1234567890abcdef"}}]}]}
        """
        try Data(libraryJSON.utf8).write(to: tempDir.appendingPathComponent("YourLibrary.json"))
        try Data(playlistJSON.utf8).write(to: tempDir.appendingPathComponent("Playlist1.json"))
        try Data("ignored".utf8).write(to: tempDir.appendingPathComponent("ReadMeFirst.txt"))

        let archiveURL = try SpotifyImportView.packageSpotifyFolder(tempDir)
        defer { try? FileManager.default.removeItem(at: archiveURL) }

        let parsed = try SpotifyExport.read(url: archiveURL)
        XCTAssertEqual(parsed.tracks.count, 1)
        XCTAssertEqual(parsed.tracks.first?.title, "Horizonte")
        XCTAssertEqual(parsed.tracks.first?.saved, true)
        XCTAssertEqual(parsed.playlists.map(\.name), ["Ruta Nocturna"])
    }

    func testSpotifyFolderPackagerRejectsEmptyFolder() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-spotify-empty-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        XCTAssertThrowsError(try SpotifyImportView.packageSpotifyFolder(tempDir)) { error in
            XCTAssertEqual(error as? SpotifyExportError, .unsupported)
        }
    }

    func testMacLogoVariantsRenderAndCustomLogoImportsToIsolatedRoot() throws {
        let suiteName = "openfy.test.logo.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let themeStore = ThemeStore(defaults: defaults)

        for style in ThemeStyle.allCases {
            themeStore.select(style: style)
            for scheme in [ColorScheme.light, .dark] {
                let colors = themeStore.palette(for: scheme)
                for variant in ["auto", "classic", "lilac"] {
                    let image = AppearancePreferences.macLogoImage(
                        logo: variant,
                        customPath: "",
                        colors: colors,
                        themeStore: themeStore,
                        colorScheme: scheme
                    )
                    XCTAssertNotNil(image, "Expected logo image for \(style.rawValue)/\(variant)")
                    XCTAssertEqual(image?.size.width, 512)
                }
            }
        }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-logo-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let sourceURL = tempRoot.appendingPathComponent("sample.png")
        try MacTestHost.png(CGSize(width: 128, height: 128)).write(to: sourceURL)

        let importedPath = try AppearancePreferences.importCustomLogo(from: sourceURL, root: tempRoot)
        XCTAssertTrue(FileManager.default.fileExists(atPath: importedPath))

        let customImage = AppearancePreferences.macLogoImage(
            logo: "custom",
            customPath: importedPath,
            colors: .classicDark,
            themeStore: themeStore,
            colorScheme: .dark
        )
        XCTAssertNotNil(customImage)
        XCTAssertEqual(customImage?.size.width, 512)
    }

    func testContactReportSupportsMacOSPlatform() {
        XCTAssertTrue(ContactReport.platforms.contains("macOS"))
        XCTAssertEqual(
            ContactReport.subject(bug: true, area: "playback", platform: "macOS", version: "1.0.0 beta", build: "1"),
            "[Openfy] Error · Reproducción · macOS 1.0.0 beta (1)"
        )
        XCTAssertEqual(
            ContactReport.subject(bug: false, area: "other", platform: "macOS", version: "1.0.0 beta", build: "1"),
            "[Openfy] Mejora · macOS 1.0.0 beta (1)"
        )
    }

    func testAudioTestPageUsesAllTenDiagnosticSongs() {
        XCTAssertEqual(AudioTestPage.songs.count, 10)
        for song in AudioTestPage.songs {
            XCTAssertEqual(song.id.count, 11)
            XCTAssertFalse(song.title.isEmpty)
            XCTAssertFalse(song.artist.isEmpty)
        }
    }

    func testSettingsPagesRenderAcrossAllFourThemesWithoutLeakingWindows() throws {
        let suiteName = "openfy.test.settings.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-settings-host-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let database = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: database, filesRoot: tempRoot, defaults: defaults)
        let themeStore = ThemeStore(defaults: defaults)
        let syncStore = SQLiteSyncStore(database: database, library: library)
        let syncClient = SyncClient(store: syncStore, deviceName: "Mac de prueba")
        let sync = SyncCoordinator(store: syncStore, client: syncClient, discovery: LanDiscovery(), library: library)
        let link = LinkModel.preview
        defer { link.stop() }
        let login = MockLoginItemController()

        for style in ThemeStyle.allCases {
            themeStore.select(style: style)
            let colors = themeStore.palette(for: .dark)
            let sample = VStack {
                MacSettingsPage(windows: nil, loginController: login)
                DevicesPage(link: link)
                AboutPage()
            }
            .environment(\.openfyColors, colors)
            .environmentObject(themeStore)
            .environmentObject(library)
            .environmentObject(sync)
            .defaultAppStorage(defaults)

            let host = NSHostingView(rootView: sample)
            let window = MacTestHost.show(host, size: CGSize(width: 940, height: 660))
            MacTestHost.close(window)
        }
    }

    func testOpenfyColorsResolveCachesIdenticalInstancesAcrossRepeatedLookups() {
        let first = OpenfyColors.resolve(
            style: .glass,
            mode: .dark,
            colorScheme: .dark,
            selection: .custom("#6366F1")
        )
        let second = OpenfyColors.resolve(
            style: .glass,
            mode: .dark,
            colorScheme: .dark,
            selection: .custom("#6366F1")
        )
        XCTAssertTrue(first === second)

        let clay = OpenfyColors.resolve(
            style: .clay,
            mode: .dark,
            colorScheme: .dark,
            selection: .custom("#6366F1")
        )
        let lightGlass = OpenfyColors.resolve(
            style: .glass,
            mode: .light,
            colorScheme: .light,
            selection: .custom("#6366F1")
        )
        let otherSeed = OpenfyColors.resolve(
            style: .glass,
            mode: .dark,
            colorScheme: .dark,
            selection: .custom("#FF6B4A")
        )
        XCTAssertFalse(first === clay)
        XCTAssertFalse(first === lightGlass)
        XCTAssertFalse(first === otherSeed)
        XCTAssertTrue(
            OpenfyColors.resolve(style: .classic, mode: .dark, colorScheme: .dark, selection: nil) === OpenfyColors.classicDark
        )
        let classicLightA = OpenfyColors.resolve(style: .classic, mode: .light, colorScheme: .light, selection: nil)
        let classicLightB = OpenfyColors.resolve(style: .classic, mode: .light, colorScheme: .light, selection: nil)
        XCTAssertTrue(classicLightA === classicLightB)
        XCTAssertFalse(classicLightA === OpenfyColors.classicDark)
    }

    func testThemeStoreSkipsDuplicateSelectionsAndAppliesMacAppearanceSynchronously() throws {
        let suiteName = "openfy.test.themestore.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ThemeStore(defaults: defaults)
        XCTAssertFalse(store.appliesAppearanceOnModeChange)

        var notifications = 0
        let cancellable = store.objectWillChange.sink { notifications += 1 }
        defer { cancellable.cancel() }

        store.select(style: store.style)
        store.select(mode: store.mode)
        XCTAssertEqual(notifications, 0)

        store.select(style: .glass)
        XCTAssertEqual(notifications, 1)
        store.select(style: .glass)
        XCTAssertEqual(notifications, 1)

        let previousAppearance = NSApp?.appearance
        defer { NSApp?.appearance = previousAppearance }

        store.appliesAppearanceOnModeChange = true
        store.select(mode: .light)
        if let app = NSApp {
            XCTAssertEqual(app.appearance?.name, .aqua)
        }
        store.select(mode: .dark)
        if let app = NSApp {
            XCTAssertEqual(app.appearance?.name, .darkAqua)
        }
    }

    func testAppearancePreferencesCachesResolvedUIFonts() {
        let first = AppearancePreferences.uiFont(.system, size: 13, weight: .semibold)
        let second = AppearancePreferences.uiFont(.system, size: 13, weight: .semibold)
        let differentSize = AppearancePreferences.uiFont(.system, size: 14, weight: .semibold)
        XCTAssertTrue(first === second)
        XCTAssertFalse(first === differentSize)
    }

    func testOpenfySurfacePreservesChildIdentityAcrossAllFourThemeStyles() throws {
        let suiteName = "openfy.test.surface.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ThemeStore(defaults: defaults)
        final class Counter { var value = 0 }
        let creations = Counter()

        let root = ThemeHostView(themeStore: store) {
            SurfaceIdentityProbe { creations.value += 1 }
                .frame(width: 120, height: 32)
                .openfySurface(.control, cornerRadius: 12)
        }
        .defaultAppStorage(defaults)

        let host = NSHostingView(rootView: root)
        let window = MacTestHost.show(host, size: CGSize(width: 320, height: 120))
        defer { MacTestHost.close(window) }

        for style in [ThemeStyle.glass, .clay, .minimal, .classic] {
            store.select(style: style)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            host.layoutSubtreeIfNeeded()
        }

        XCTAssertEqual(creations.value, 1)
    }
}
