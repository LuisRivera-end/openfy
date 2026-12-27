using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.Graphics.Canvas;
using Openfy.Core;
using Openfy.Windows.Services;
using Windows.Graphics.Capture;
using Windows.Graphics.DirectX;

namespace Openfy.Windows.Views;

public sealed partial class PlayerWindow
{
    // RenderTargetBitmap alone omits WebView2. Capture only this app window after composition.
    private static async Task<object> CaptureStudioAsync(Window window, string path)
    {
        await Task.Delay(450);
        var item = MainWindow.CaptureItemForWindow(WindowsIntegration.Handle(window));
        var device = CanvasDevice.GetSharedDevice();
        using var frames = Direct3D11CaptureFramePool.CreateFreeThreaded(device,
            DirectXPixelFormat.B8G8R8A8UIntNormalized, 1, item.Size);
        using var session = frames.CreateCaptureSession(item);
        session.IsCursorCaptureEnabled = false;
        session.StartCapture();
        long deadline = Environment.TickCount64 + 5000;
        while (Environment.TickCount64 < deadline)
        {
            using var frame = frames.TryGetNextFrame();
            if (frame != null)
            {
                using var bitmap = CanvasBitmap.CreateFromDirect3D11Surface(device, frame.Surface);
                await bitmap.SaveAsync(path, CanvasBitmapFileFormat.Png);
                return new { frame.ContentSize.Width, frame.ContentSize.Height };
            }
            await Task.Delay(50);
        }
        throw new TimeoutException("No llegó la captura de la ventana de Escenas.");
    }

    internal async Task<object> VerifyScenesAsync(string directory, MainWindow main)
    {
        static void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
        async Task Until(Func<Task<bool>> condition, string message)
        {
            long start = Environment.TickCount64;
            while (Environment.TickCount64 - start < 20000)
            {
                model.Tick();
                if (await condition()) return;
                await Task.Delay(60);
            }
            throw new InvalidOperationException(message);
        }

        var result = new Dictionary<string, object>();
        var song = model.Library.Tracks.OrderBy(track => track.Title).First();
        await model.PlayAsync(model.Describe(new("local", song.Id)));
        model.Engine.Pause();
        await model.SeekAsync(2.05);
        await Until(() => Task.FromResult(model.Lyrics is { Status: "synced" }), "Falta la letra de prueba sincronizada.");
        model.ShowLocal("settings", "playback");
        model.Settings.BigPictureStyle = "scenes";
        model.NotifySettingsChanged();
        await Until(() => Task.FromResult(StudioVisible), "No arrancó el escenario en WinUI.");
        await Until(() => Task.FromResult(main.SceneEditor?.Painted == true), "No arrancó el estudio en Ajustes.");
        var editor = main.SceneEditor!;
        var core = sceneStudio!.Core!;
        async Task<bool> Check(string expression, bool preview = false) =>
            await (preview ? editor.Core! : core).ExecuteScriptAsync("(() => {const q = s => document.querySelector(s); const stage = q('.scenes'); return !!(" + expression + ")})()") == "true";
        async Task Click(string selector, bool preview = false)
        {
            string element = $"q({JsonSerializer.Serialize(selector)})";
            Require(await Check($"{element} && ({element}.click(), true)", preview), "No se encontró " + selector);
            await Task.Delay(40);
        }
        async Task State(string expression, string message, bool preview = false)
        {
            try { await Until(() => Check("stage && " + expression, preview), message); }
            catch (InvalidOperationException)
            {
                var state = await (preview ? editor.Core! : core).ExecuteScriptAsync(
                    "({ hidden:document.hidden, scene:document.querySelector('.scenes')?.dataset, width:innerWidth, height:innerHeight })");
                throw new InvalidOperationException(message + " " + state);
            }
        }

        await State("stage.dataset.renderer === 'webgl' && q('.scenes-word.is-current')?.dataset.line === '2'", "El reloj o WebGL no llegó al verso 3.");
        Require(pictureInfoView?.Visibility == Visibility.Collapsed && pictureArtView?.Visibility == Visibility.Collapsed,
            "La portada de Clásico se superpuso al reproductor de Escenas.");
        await State("q('.scenes-header-track') && q('.scenes-context') && q('.scenes-header-track').getBoundingClientRect().bottom < q('.is-current').getBoundingClientRect().top", "El título se superpone a la letra.");
        await State("q('[data-controls=full]') && parseFloat(getComputedStyle(q('.scenes-stack')).bottom) >= innerHeight * .219", "La pila no reservó espacio para los controles.");
        string first = await core.ExecuteScriptAsync("document.querySelector('.scenes').dataset.scene");
        // Test routing through the native stage as well as the DOM. Transparent
        // WinUI containers must not swallow a real pointer over either control.
        foreach (var selector in new[] { ".scenes-picker-button", ".scenes-header-heart" })
        {
            string center = await core.ExecuteScriptAsync($"(() => {{ const b = document.querySelector('{selector}').getBoundingClientRect(); return [(b.left + b.width/2)/innerWidth, (b.top + b.height/2)/innerHeight] }})()");
            var uv = JsonSerializer.Deserialize<double[]>(center)!;
            var point = new global::Windows.Foundation.Point(uv[0] * rootElement.ActualWidth, uv[1] * rootElement.ActualHeight);
            var hits = Microsoft.UI.Xaml.Media.VisualTreeHelper.FindElementsInHostCoordinates(point, rootElement).ToList();
            Require(hits.Contains(sceneStudio.Root), "El control no recibe el puntero en WinUI " + selector);
        }
        result["first"] = await CaptureStudioAsync(this, Path.Combine(directory, "studio-first.png"));
        await core.ExecuteScriptAsync("""
            (() => {
              const input = document.querySelector('.scenes-header-progress-input')
              input.value = '9.5'
              input.dispatchEvent(new Event('input', { bubbles: true }))
            })()
            """);
        await Until(() => Task.FromResult(Math.Abs(model.LivePosition - 9.5) < .05), "La barra de la cabecera no movió el audio.");
        await State($"stage.dataset.scene !== {first} && Number(stage.dataset.section) > 0", "No rotó por sección.");
        main.Activate();
        editor.Root.StartBringIntoView(new BringIntoViewOptions { VerticalAlignmentRatio = .5, AnimationDesired = false });
        await State("stage.dataset.renderer === 'webgl' && q('.scenes-gallery')", "No hay galería en Ajustes.", true);
        await Click("[data-testid=scene-tile-horizon]", true);
        await Click("[data-testid=studio-preset-cosmic-eclipse]", true);
        await Click("[data-testid=scene-spatial-3d]", true);
        await State("stage.dataset.spatial === '3d'", "No se dibujó la vista previa en 3D.", true);
        result["settings"] = await CaptureStudioAsync(main.Host, Path.Combine(directory, "studio-settings.png"));
        Activate();
        await State("stage.dataset.spatial === '3d' && stage.dataset.variant === 'cosmic-eclipse'", "No llegó el cambio de Ajustes al reproductor.");
        PictureActivity();
        await Click(".scenes-picker-button");
        await Until(() => Task.FromResult(StudioEditing), "No abrió el menú en directo.");
        result["live"] = await CaptureStudioAsync(this, Path.Combine(directory, "studio-live.png"));
        await Click("[data-testid=popover-studio-reset]");
        await State("!stage.dataset.spatial && stage.dataset.variant === 'original'", "No se restableció el editor.", true);

        string manifest = Path.Combine(model.Host.Root, "tests", "fixtures", "scenes-studio-contract.json");
        using var contract = JsonDocument.Parse(await File.ReadAllTextAsync(manifest));
        var frames = new Dictionary<string, int>();
        var samples = new HashSet<string>();
        bool fullFrames = Environment.GetCommandLineArgs().Contains("--scenes-full-frames");
        foreach (var group in contract.RootElement.GetProperty("navigation").GetProperty("variants").EnumerateObject())
        {
            string scene = group.Name;
            await Click($"[data-testid=scene-tile-{scene}]");
            foreach (string id in group.Value.EnumerateArray().Select(item => item.GetString()!).Prepend("original"))
            {
                await Click($"[data-testid=popover-preset-{id}]");
                foreach (bool spatial in new[] { false, true })
                {
                    string key = (spatial ? "3d-" : "") + (id == "original" ? scene : id);
                    if (spatial) await Click("[data-testid=popover-spatial-3d]");
                    // Vue updates the selected ID before the compositor swaps its program.
                    // Wait for a post-selection animation frame, then for the actual WebGL mode.
                    await core.ExecuteScriptAsync("window.sceneSettled = false; requestAnimationFrame(() => requestAnimationFrame(() => { window.sceneSettled = true }))");
                    string mode = spatial ? "stage.dataset.spatial === '3d'" : "!stage.dataset.spatial";
                    await State($"window.sceneSettled && stage.dataset.scene === '{scene}' && stage.dataset.variant === '{id}' && {mode} && stage.dataset.renderer === 'webgl'", "No se dibujó " + key);
                    string sample = await core.ExecuteScriptAsync($$"""
                        (() => {
                          const canvas = document.querySelector('.scenes-canvas')
                          const gl = canvas.getContext('webgl2')
                          if (!gl || gl.isContextLost() || gl.getError()) return null
                          if ({{(fullFrames ? "true" : "false")}}) return canvas.toDataURL('image/png').split(',')[1]
                          const out = document.createElement('canvas')
                          out.width = 320
                          out.height = 180
                          out.getContext('2d').drawImage(canvas, 0, 0, 320, 180)
                          return out.toDataURL('image/png').split(',')[1]
                        })()
                        """);
                    string? png = JsonSerializer.Deserialize<string>(sample);
                    Require(png is { Length: > 3000 }, $"Lienzo vacío o error de WebGL en {key}.");
                    byte[] pixels = Convert.FromBase64String(png!);
                    await File.WriteAllBytesAsync(Path.Combine(directory, key + ".png"), pixels);
                    frames[key] = pixels.Length;
                    Require(samples.Add(Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(pixels))), "Se repitió un fotograma en " + key);
                    if (spatial) await Click("[data-testid=popover-spatial-3d]");
                }
            }
            await Click("[data-testid=scene-variants-back]");
        }
        Require(frames.Count == 2 * (contract.RootElement.GetProperty("scenes").GetArrayLength() + contract.RootElement.GetProperty("presets").GetArrayLength() - 1), "Catálogo incompleto.");
        result["frames"] = frames;
        await Click("[data-testid=scene-tile-nebula]");
        await Click("[data-testid=popover-preset-spiral-galaxy]");
        await Click("[data-testid=popover-spatial-3d]");
        await Click(".scenes-picker-button");
        await State("stage.dataset.spatial === '3d' && stage.dataset.variant === 'spiral-galaxy'", "Falta Galaxia espiral.");
        await State("stage.dataset.variant === 'spiral-galaxy' && stage.dataset.spatial === '3d'", "No se actualizó el editor.", true);
        result["galaxy"] = await CaptureStudioAsync(this, Path.Combine(directory, "studio-galaxy.png"));
        await model.ToggleAsync();
        await State("Number(q('.scenes-header-progress-input')?.value) > 9.8", "El reloj nativo no avanzó.");
        model.Engine.Pause(); model.Tick();
        await Task.Delay(250);
        string paused = await core.ExecuteScriptAsync("document.querySelector('canvas').toDataURL().slice(8000,8500)");
        await Task.Delay(250);
        Require(paused == await core.ExecuteScriptAsync("document.querySelector('canvas').toDataURL().slice(8000,8500)"), "La pausa no detuvo el escenario.");
        model.Settings.BigPictureStyle = "classic"; model.NotifySettingsChanged();
        Require(sceneStudio == null && main.SceneEditor == null, "Clásico retuvo una superficie del estudio.");
        model.Settings.BigPictureStyle = "scenes"; model.NotifySettingsChanged();
        await Until(async () => StudioVisible && await sceneStudio!.Core!.ExecuteScriptAsync("document.querySelector('.scenes')?.dataset.variant") == "\"spiral-galaxy\"", "La elección no sobrevivió al cierre.");
        model.Settings.BigPictureStyle = "classic"; model.NotifySettingsChanged();
        model.ShowLocal("library");
        // Exercise the existing Direct3D recovery path, including its lyric layout, section changes and switch back.
        result["recovery"] = await VerifyFallbackScenesAsync(directory);
        return result;
    }
}
