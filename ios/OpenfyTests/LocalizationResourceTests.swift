import XCTest
@testable import Openfy

final class LocalizationResourceTests: XCTestCase {
    private func table(_ language: String) throws -> [String: String] {
        let url = try XCTUnwrap(Bundle.main.url(
            forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language
        ))
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "\(language).lproj")
        let data = try Data(contentsOf: url)
        let value = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return try XCTUnwrap(value as? [String: String])
    }

    func testPackagedLanguagesPreserveKeysAndArguments() throws {
        let spanish = try table("es")
        let english = try table("en")
        XCTAssertEqual(Set(english.keys), Set(spanish.keys))
        let pattern = try NSRegularExpression(pattern: #"%([0-9]+\$)?(@|lld|d|f)"#)
        func arguments(_ value: String) -> [String] {
            let source = value as NSString
            return pattern.matches(in: value, range: NSRange(location: 0, length: source.length))
                .map { source.substring(with: $0.range) }.sorted()
        }
        for (key, original) in spanish {
            let translation = try XCTUnwrap(english[key], key)
            XCTAssertFalse(translation.isEmpty, key)
            XCTAssertEqual(arguments(original), arguments(translation), key)
        }
    }

    func testEnglishNavigationPreferencesAndMix() throws {
        let english = try table("en")
        let spanish = try table("es")
        for (key, value) in [
            "Reconocer canción": "Recognize song", "Escuchando…": "Listening…", "Añadir a lista": "Add to playlist",
            "Inicio": "Home", "Buscar": "Search", "Biblioteca": "Library", "Descargas": "Downloads",
            "Ajustes": "Settings", "Idioma": "Language", "Personalización": "Personalization",
            "Movimiento ambiente": "Ambient motion", "Animaciones de interfaz": "Interface animations",
            "Canciones": "Songs", "Álbumes": "Albums", "Artistas": "Artists"
        ] {
            XCTAssertEqual(english[key], value, key)
            XCTAssertEqual(spanish[key], key, key)
        }
        XCTAssertEqual(AppearancePreferences.localized("Buscar", locale: Locale(identifier: "en-US")), "Search")
        XCTAssertEqual(AppearancePreferences.localized("Buscar", locale: Locale(identifier: "es-MX")), "Buscar")
        let format = try XCTUnwrap(english["player.mix.a11yTracks"])
        XCTAssertEqual(String(format: format, "A", "B"), "from A to B")
        XCTAssertEqual(spanish["player.mix.a11yTracks"], "de %1$@ a %2$@")
    }
}
