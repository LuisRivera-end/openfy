import AppKit
import WebKit

/// The shaders that Scenes compiles on every trip of the Big Picture group. WebKit keeps some memory for each compiled
/// program even when the page deletes it and closes, and how much depends on the program, so the control page compiles
/// the same ones with nothing else of Scenes.
@MainActor
enum TwinShaders {
    /// The nine scenes in 2D and in 3D, three on each trip.
    static let trips = SceneSelection.backgrounds.count * 2 / 3

    /// Goes into the real page while the trips are recorded, so what it had no time to compile is not counted either.
    static let probe = WKUserScript(source: """
    window.twinPrograms = [];
    (() => {
      const link = WebGL2RenderingContext.prototype.linkProgram;
      WebGL2RenderingContext.prototype.linkProgram = function (program) {
        window.twinPrograms.push(this.getAttachedShaders(program)
          .map(shader => [this.getShaderParameter(shader, this.SHADER_TYPE), this.getShaderSource(shader)]));
        return link.call(this, program);
      };
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: true)

    /// What the page in these windows has compiled, as JSON.
    static func collect(in windows: [NSWindow]) async -> String? {
        func page(_ view: NSView) -> WKWebView? {
            if let web = view as? WKWebView { return web }
            for child in view.subviews { if let web = page(child) { return web } }
            return nil
        }
        for window in windows {
            guard let content = window.contentView, let web = page(content) else { continue }
            let programs = try? await web.evaluateJavaScript("JSON.stringify(window.twinPrograms)") as? String
            return programs?.replacingOccurrences(of: "</", with: "<\\/")
        }
        return nil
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
}
