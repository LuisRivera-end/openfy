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
        try await page("button('Crear cuenta de Openfy') && document.body.innerText.includes('Entorno local de pruebas')")
        try await run("button('Crear cuenta de Openfy').click()")
        try await page("document.querySelector('.of-login input[autocomplete=username]')")
        try await run("""
        fill('input[type=email]', '\(email)')
        fill('input[type=password]', 'Solo-para-pruebas')
        fill('input[autocomplete=username]', '\(handle)')
        fill('input[maxlength="48"]', '\(name)')
        document.querySelector('.of-login input[type=checkbox]').click()
        """)
        try await page("button('Crear perfil') && !button('Crear perfil').disabled")
        try await run("button('Crear perfil').click()")
        try await wait("No se abrió el perfil nuevo") { model.view?.route == "mine" && model.view?.profile?.link != nil && model.identity != nil }
    }

    /// Two flat GIF frames of 12 by 4 pixels, chosen as the banner.
    func addBanner() async throws {
        model.command("edit")
        try await page("document.querySelector('input[accept*=\"video\"]')")
        try await run("""
        (() => {
          const bytes = Uint8Array.from(atob('R0lGODlhDAAEAPAAAPjstvbYsyH/C05FVFNDQVBFMi4wAwEAAAAh+QQAKAAAACwAAAAADAAEAAAIDgABCBxIsKDBgwgTDgwIACH5BAAoAAAALAAAAAAMAAQAgPjstvbYswgOAAMIHEiwoMGDCBMODAgAOw=='), c => c.charCodeAt(0))
          const file = document.querySelector('input[accept*="video"]'), input = new DataTransfer()
          input.items.add(new File([bytes], 'banner.gif', { type: 'image/gif' }))
          file.files = input.files
          file.dispatchEvent(new Event('change', { bubbles: true }))
        })()
        """)
        try await page("button('Guardar banner') && !button('Guardar banner').disabled")
        try await run("button('Guardar banner').click()")
        try await page("document.querySelector('.of-editor .of-art img') && !document.querySelector('.of-dialog')")
        try await run("button('Volver').click()")
        try await wait("No llegó el banner") { model.view?.route == "mine" && model.banner != nil && model.profileTheme != nil }
    }
}
