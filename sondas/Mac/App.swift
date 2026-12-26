import SwiftUI
import WebKit
import Metal

@main
struct SondaApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView().frame(width: 1440, height: 900)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
    }
}

final class Leaky {
    var other: Leaky?
    let payload = [UInt8](repeating: 7, count: 4096)
}

func makeCycles() {
    for _ in 0..<20 {
        let a = Leaky(), b = Leaky()
        a.other = b
        b.other = a
    }
}

struct ContentView: View {
    @State private var count = 0
    @State private var gl = "loading"
    @State private var started = Date()

    var body: some View {
        VStack(spacing: 12) {
            TimelineView(.animation) { context in
                Text(String(format: "t = %.2f", context.date.timeIntervalSince(started)))
                    .font(.system(size: 36, design: .monospaced))
            }
            Button("Pulsar") { count += 1 }.accessibilityIdentifier("button")
            Text("count \(count)").accessibilityIdentifier("count")
            Text(gl).accessibilityIdentifier("gl")
            WebGLView(report: { gl = $0 })
        }
        .padding()
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            NSApplication.shared.activate(ignoringOtherApps: true)
            if args.contains("-leak") { makeCycles() }
            if args.contains("-hang") {
                Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in Thread.sleep(forTimeInterval: 0.7) }
            }
        }
    }
}

struct WebGLView: NSViewRepresentable {
    let report: (String) -> Void

    func makeCoordinator() -> Bridge { Bridge(report: report) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(context.coordinator, name: "probe")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.loadHTMLString(Self.html, baseURL: nil)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}

    static func dismantleNSView(_ view: WKWebView, coordinator: Bridge) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "probe")
    }

    final class Bridge: NSObject, WKScriptMessageHandler {
        let report: (String) -> Void
        init(report: @escaping (String) -> Void) { self.report = report }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            let metal = MTLCreateSystemDefaultDevice()?.name ?? "none"
            let text = "\(message.body) | metal=\(metal)"
            NSLog("SONDA GL %@", text)
            report(text)
        }
    }

    static let html = """
    <!doctype html><body style="margin:0;background:#102"><canvas id="c" width="1200" height="560"></canvas><script>
    const gl = document.getElementById('c').getContext('webgl2');
    const post = t => window.webkit.messageHandlers.probe.postMessage(t);
    if (!gl) { post('WebGL2 unavailable'); } else {
      const info = gl.getExtension('WEBGL_debug_renderer_info');
      const renderer = gl.getParameter(info ? info.UNMASKED_RENDERER_WEBGL : gl.RENDERER);
      const shader = (type, src) => { const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s); shaders.push(s); return s; };
      const shaders = [];
      const p = gl.createProgram();
      gl.attachShader(p, shader(gl.VERTEX_SHADER, '#version 300 es\\nvoid main(){vec2 v=vec2((gl_VertexID&1)*4-1,(gl_VertexID&2)*2-1);gl_Position=vec4(v,0,1);}'));
      gl.attachShader(p, shader(gl.FRAGMENT_SHADER, '#version 300 es\\nprecision highp float;uniform float t;out vec4 o;void main(){vec2 u=gl_FragCoord.xy/200.;o=vec4(.5+.5*sin(u.x+t*3.),.5+.5*sin(u.y+t*2.),.5+.5*sin(u.x+u.y+t),1);}'));
      gl.linkProgram(p); gl.useProgram(p);
      const time = gl.getUniformLocation(p, 't');
      let frames = 0, sent = false; const start = performance.now();
      const draw = now => { gl.uniform1f(time, now / 1000); gl.drawArrays(gl.TRIANGLES, 0, 3); frames++;
        if (!sent && now - start > 3000) { sent = true; const px = new Uint8Array(4); gl.readPixels(100, 100, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px);
          post('WebGL2 ' + gl.getParameter(gl.VERSION) + ' renderer=' + renderer + ' rafFps=' + (frames * 1000 / (now - start)).toFixed(1) + ' linked=' + gl.getProgramParameter(p, gl.LINK_STATUS) + ' glError=' + gl.getError() + ' pixel=' + px.join(',') + ' shaderLog=' + shaders.map(s => gl.getShaderInfoLog(s)).join('|')); }
        requestAnimationFrame(draw); };
      requestAnimationFrame(draw);
    }
    </script>
    """
}
