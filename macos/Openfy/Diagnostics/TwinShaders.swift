import AppKit
import WebKit

/// The shaders that Scenes compiles on every trip of the Big Picture group. WebKit keeps some memory for each compiled
/// program even when the page deletes it and closes, and how much depends on the program, so the control page compiles
/// the same ones with nothing else of Scenes.
@MainActor
enum TwinShaders {
    /// The nine scenes in 2D and in 3D, three on each trip.
    static let trips = SceneSelection.backgrounds.count * 2 / 3

    /// One list of programs for each trip, as JSON. Nil when a trip compiled none.
    static func record() async throws -> [String]? {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(SceneSchemeHandler(), forURLScheme: SceneSchemeHandler.scheme)
        configuration.userContentController.addUserScript(WKUserScript(
            source: hook, injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        configuration.userContentController.add(Mute(), name: "scenes")
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 1280, height: 720), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let web = WKWebView(frame: .zero, configuration: configuration)
        window.contentView = web
        window.makeKeyAndOrderFront(nil)
        defer {
            configuration.userContentController.removeAllScriptMessageHandlers()
            window.contentView = nil
            window.close()
        }
        var found: [String] = []
        for trip in 0..<trips {
            guard var address = URLComponents(url: SceneSchemeHandler.page, resolvingAgainstBaseURL: false) else { return nil }
            address.fragment = "stage" + SceneStudioContract.suffix
            // Only the fragment stays the same, so a new query makes it a new document.
            address.queryItems = [URLQueryItem(name: "trip", value: String(trip))]
            guard let url = address.url else { return nil }
            web.load(URLRequest(url: url))
            guard try await wait(for: "typeof window.receiveScene === 'function'", in: web) else { return nil }
            for offset in 0..<3 {
                let scene = trip * 3 + offset
                let message = offset == 0 ? "setup" : "preferences"
                _ = try? await web.evaluateJavaScript("""
                receiveScene({ type: '\(message)', preferences: JSON.stringify(\(try preferences(scene))) });
                \(offset == 0 ? song : "") 0
                """)
                try await Task.sleep(for: .milliseconds(900))
            }
            guard try await wait(for: "window.twinPrograms.length > 0", in: web),
                  let programs = try? await web.evaluateJavaScript("JSON.stringify(window.twinPrograms)") as? String
            else { return nil }
            found.append(programs.replacingOccurrences(of: "</", with: "<\\/"))
            _ = try? await web.evaluateJavaScript("receiveScene({ type: 'dispose' }); 0")
        }
        return found
    }

    /// Compiles the programs, draws once with each one and lets go of everything, as Scenes does when it closes.
    static func page(_ programs: String) -> String {
        """
        <!doctype html><title>Control</title><canvas width="640" height="360"></canvas>
        <script>
        const gl = document.querySelector('canvas').getContext('webgl2')
        const programs = \(programs).map(shaders => {
          const program = gl.createProgram()
          for (const [type, source] of shaders) {
            const shader = gl.createShader(type)
            gl.shaderSource(shader, source)
            gl.compileShader(shader)
            gl.attachShader(program, shader)
            gl.deleteShader(shader)
          }
          gl.linkProgram(program)
          gl.useProgram(program)
          gl.drawArrays(gl.TRIANGLES, 0, 3)
          return program
        })
        requestAnimationFrame(() => requestAnimationFrame(() => {
          gl.useProgram(null)
          for (const program of programs) gl.deleteProgram(program)
          gl.getExtension('WEBGL_lose_context').loseContext()
        }))
        </script>
        """
    }

    /// The page tells its host what happens and fails without one.
    private final class Mute: NSObject, WKScriptMessageHandler {
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {}
    }

    private static func wait(for condition: String, in web: WKWebView) async throws -> Bool {
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("!!(\(condition))")) as? Bool == true { return true }
            try await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private static func preferences(_ scene: Int) throws -> String {
        let count = SceneSelection.backgrounds.count
        let name = SceneSelection.backgrounds[scene % count]
        let values = [
            "openfy-big-picture-scene-mode": "single", "openfy-big-picture-scene": name,
            "openfy-big-picture-single-scene": name, "openfy-scenes-3d": (scene / count) % 2 == 1 ? "on" : "off"
        ]
        return String(decoding: try JSONSerialization.data(withJSONObject: values), as: UTF8.self)
    }

    private static let hook = """
    window.twinPrograms = [];
    (() => {
      const link = WebGL2RenderingContext.prototype.linkProgram;
      WebGL2RenderingContext.prototype.linkProgram = function (program) {
        window.twinPrograms.push(this.getAttachedShaders(program)
          .map(shader => [this.getShaderParameter(shader, this.SHADER_TYPE), this.getShaderSource(shader)]));
        return link.call(this, program);
      };
    })();
    """

    private static let song = """
    receiveScene({ type: 'options', expanded: true, theme: {}, effects: true, idle: false, force24: false,
      locale: 'es-MX', motion: true, transparency: 'default' });
    receiveScene({ type: 'track', track: { id: 'control', title: 'A', artist: 'B', favorite: false, artwork: null,
      palette: [], lines: null } });
    receiveScene({ type: 'clock', playing: true, position: 1, duration: 30, bass: 0, mid: 0, high: 0 });
    """
}
