import AppKit
import WebKit

/// Walks Amigos with invented accounts against the service that `scripts/social-local.mjs` starts on this machine.
/// Only the tests and the stability runs use it, and both are tied to the local address.
@MainActor
struct SocialRehearsal {
    struct Failure: Error, CustomStringConvertible { let description: String }

    static let origin = "http://127.0.0.1:4188"
    /// Generated libraries and tests never reach the public service.
    static var isolated: Bool { ScreenshotFixtures.active || NSClassFromString("XCTestCase") != nil }

    let model: SocialModel

    func wait(_ what: String, seconds: Double = 20, _ condition: () -> Bool) async throws {
        let limit = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < limit else {
                throw Failure(description: "\(what): \(model.phase), \(model.view?.route ?? "sin vista"), primer plano \(model.foreground), banner \(model.view?.profile?.banner ?? "-")/\(model.banner?.id ?? "-"), \(model.view?.error ?? "")")
            }
            try await Task.sleep(for: .milliseconds(60))
        }
    }

    func route(_ route: String) async throws { try await wait("No se llegó a \(route)") { model.view?.route == route } }

    func find(_ route: String, _ key: String) -> FormNode? { model.forms[route]?.nodes.first { $0.key == key } }

    /// Waits until the session describes that control of a native form.
    func node(_ route: String, _ key: String) async throws { try await wait("Falta \(key) en \(route)") { find(route, key) != nil } }

    private static let helpers = """
    window.fill = (selector, value) => { const field = document.querySelector(selector); field.value = value; field.dispatchEvent(new Event('input', { bubbles: true })) };
    window.button = label => [...document.querySelectorAll('button')].find(node => node.textContent.trim() === label);
    """

    /// Waits until the open form fulfils the expression.
    func page(_ expression: String) async throws {
        let limit = Date().addingTimeInterval(20)
        while true {
            let form = model.panelForm ?? model.pageForm
            if let form, form.loaded, let web = form.web,
               (try? await web.evaluateJavaScript(Self.helpers + "!!(" + expression + ")")) as? Bool == true { return }
            guard Date() < limit else {
                let text = try? await (model.panelForm ?? model.pageForm)?.web?.evaluateJavaScript("document.visibilityState + ' · ' + document.body.innerText.slice(0, 900)")
                throw Failure(description: "La página no cumplió \(expression): \(model.view?.route ?? "sin vista"), \(text ?? "")")
            }
            try await Task.sleep(for: .milliseconds(80))
        }
    }

    func run(_ script: String) async throws {
        guard let web = (model.panelForm ?? model.pageForm)?.web else { throw Failure(description: "No hay un formulario abierto") }
        _ = try await web.evaluateJavaScript(Self.helpers + script + "; true")
    }

    /// The local service gives moderation to this address, and its pictures do not wait for a review.
    static let moderator = "moderador@example.test"

    /// Creates an invented account and ends on its profile.
    func signUp(handle: String, name: String, email: String = moderator) async throws {
        model.open()
        try await route("friends")
        model.command("auth")
        try await node("auth", "local")
        model.input("auth", "switch", nil, nil)
        try await node("auth", "handle")
        for (key, value) in [("email", email), ("password", "Solo-para-pruebas"), ("handle", handle), ("name", name)] {
            model.input("auth", key, value, 1)
        }
        model.input("auth", "terms", true, nil)
        try await wait("El acceso no recogió los datos") { find("auth", "name")?.written == name && find("auth", "terms")?.on == true }
        model.input("auth", "submit", nil, nil)
        try await wait("No se abrió el perfil nuevo") { model.view?.route == "mine" && model.view?.profile?.link != nil && model.identity != nil }
    }

    /// Two flat GIF frames of 12 by 4 pixels, chosen as the banner.
    func addBanner() async throws {
        model.command("edit")
        try await node("edit", "portrait")
        model.input("edit", "portrait", "banner", nil)
        try await wait("No se abrió el menú del banner") { model.forms["edit"]?.sheet?.key == "menu" }
        model.input("edit", "@dismiss", nil, nil)
        try await wait("No se cerró el menú del banner") { model.forms["edit"]?.sheet == nil }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("banner-" + UUID().uuidString + ".gif")
        defer { try? FileManager.default.removeItem(at: file) }
        guard let gif = Data(base64Encoded: "R0lGODlhDAAEAPAAAPjstvbYsyH/C05FVFNDQVBFMi4wAwEAAAAh+QQAKAAAACwAAAAADAAEAAAIDgABCBxIsKDBgwgTDgwIACH5BAAoAAAALAAAAAAMAAQAgPjstvbYswgOAAMIHEiwoMGDCBMODAgAOw==") else {
            throw Failure(description: "El GIF de prueba no es válido")
        }
        try gif.write(to: file)
        await model.openPicked("edit", file, banner: true)
        try await wait("No se abrió el recorte") { model.forms["edit"]?.sheet?.key == "crop" && model.picked?.animated == true }
        model.savePicked("edit", FriendsCrop())
        try await wait("No se guardó el banner: \(model.forms["edit"]?.sheet?.nodes.last?.text ?? "")") {
            model.forms["edit"]?.sheet == nil && find("edit", "portrait")?.banner != nil
        }
        model.command("back")
        try await wait("No llegó el banner") { model.view?.route == "mine" && model.banner != nil && model.profileTheme != nil }
    }
}
