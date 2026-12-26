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
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak view] in
            view?.takeSnapshot(with: nil) { image, error in
                guard let data = image?.tiffRepresentation, let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else {
                    NSLog("SONDA SNAPSHOT failed %@", String(describing: error))
                    return
                }
                try? png.write(to: URL(fileURLWithPath: "/tmp/sonda-snapshot.png"))
            }
        }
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

    /// Six tiles, left to right: CSS red, 2D green, WebGL2 blue, WebGL2 preserved magenta, WebGL1 yellow, WebGL2 shader.
    static let html = """
    <!doctype html><body style="margin:0;background:#102;display:flex;gap:10px;align-items:flex-start">
    <div style="width:200px;height:300px;background:#f00"></div>
    <canvas id="a" width="200" height="300"></canvas><canvas id="b" width="200" height="300"></canvas>
    <canvas id="c" width="200" height="300"></canvas><canvas id="d" width="200" height="300"></canvas>
    <canvas id="e" width="200" height="300"></canvas><script>
    const post = t => window.webkit.messageHandlers.probe.postMessage(t);
    window.onerror = (message, source, line) => post('JS error ' + message + ' line ' + line);
    post('start visibility=' + document.visibilityState);
    const el = id => document.getElementById(id);
    const two = el('a').getContext('2d'); two.fillStyle = '#0f0'; two.fillRect(0, 0, 200, 300);
    const blue = el('b').getContext('webgl2'), kept = el('c').getContext('webgl2', { preserveDrawingBuffer: true }), one = el('d').getContext('webgl');
    const gl = el('e').getContext('webgl2');
    const fill = (context, r, g, b) => { if (context) { context.clearColor(r, g, b, 1); context.clear(context.COLOR_BUFFER_BIT); } };
    fill(kept, 1, 0, 1);
    const shaders = [];
    const shader = (type, src) => { const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s); shaders.push(s); return s; };
    let p, time;
    if (gl) {
      p = gl.createProgram();
      gl.attachShader(p, shader(gl.VERTEX_SHADER, '#version 300 es\\nvoid main(){vec2 v=vec2((gl_VertexID&1)*4-1,(gl_VertexID&2)*2-1);gl_Position=vec4(v,0,1);}'));
      gl.attachShader(p, shader(gl.FRAGMENT_SHADER, '#version 300 es\\nprecision highp float;uniform float t;out vec4 o;void main(){vec2 u=gl_FragCoord.xy/50.;o=vec4(.5+.5*sin(u.x+t*3.),.5+.5*sin(u.y+t*2.),1.,1);}'));
      gl.linkProgram(p); gl.useProgram(p); time = gl.getUniformLocation(p, 't');
    }
    let frames = 0, sent = false; const start = performance.now();
    const draw = now => {
      fill(blue, 0, 0, 1); fill(one, 1, 1, 0);
      if (gl) { gl.uniform1f(time, now / 1000); gl.drawArrays(gl.TRIANGLES, 0, 3); }
      frames++;
      if (!sent && now - start > 3000) { sent = true; const px = new Uint8Array(4);
        if (gl) gl.readPixels(100, 100, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px);
        const info = gl && gl.getExtension('WEBGL_debug_renderer_info');
        post((gl ? 'WebGL2 ' : 'no WebGL2 ') + 'contexts=' + [blue, kept, one, gl].map(c => !!c).join(',') + ' renderer=' + (info ? gl.getParameter(info.UNMASKED_RENDERER_WEBGL) : '?') + ' rafFps=' + (frames * 1000 / (now - start)).toFixed(1) + ' glError=' + (gl ? gl.getError() : '-') + ' pixel=' + px.join(',')); }
      requestAnimationFrame(draw); };
    requestAnimationFrame(draw);
    </script>
    """
}
