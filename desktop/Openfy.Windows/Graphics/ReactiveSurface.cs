using System.Diagnostics;
using Openfy.Core;
using System.Numerics;
using System.Runtime.InteropServices;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Openfy.Windows.ViewModels;
using Openfy.Windows.Services;
using Vortice.Direct3D;
using Vortice.Direct3D11;
using Vortice.DXGI;
using Vortice.Mathematics;
using static Vortice.Direct3D11.D3D11;
using static Vortice.DXGI.DXGI;

namespace Openfy.Windows.Graphics;

public sealed class ReactiveSurface : IDisposable
{
    private static readonly object GraphicsGate = new();
    private static ID3D11Device? device;
    private static ID3D11DeviceContext? context;
    private static ID3D11VertexShader? vertex;
    private static ID3D11PixelShader? pixel;
    private static ID3D11PixelShader? scenePixel;
    private static string? sceneFailure;
    private static bool sceneRequested;
    private static event Action? ScenesReady;
    // Guarded by GraphicsGate. The shared device lives only while a player window uses it.
    private static int deviceUsers;
    private bool usesDevice;
    private readonly SwapChainPanel panel;
    // «Escenas» Big Picture: the same swap chain draws SceneShader instead of the ambient artwork (app/lib/scenes-gl.ts).
    private static readonly Dictionary<string, float> SceneStillTime = new() { ["aurora"] = 11.4f, ["relief"] = 16.2f, ["contours"] = 29.8f };
    private ID3D11Buffer? sceneConstants;
    private volatile bool sceneMode;
    private int sceneFrom, sceneTo = -1;
    private double sceneFadeStart = double.NegativeInfinity, lastDrawTime;
    private float scenePhase = 11.4f;
    private Vector3 sceneVignette = new(.22f, .68f, .5f), sceneScrim;
    private readonly Window window;
    private readonly MainViewModel model;
    private IDXGISwapChain2? swap;
    private ID3D11RenderTargetView? target;
    private ID3D11Buffer? constants;
    private static ID3D11SamplerState? sampler;
    private readonly ID3D11Texture2D?[] artTextures = new ID3D11Texture2D?[3];
    private readonly ID3D11ShaderResourceView?[] artViews = new ID3D11ShaderResourceView?[3];
    private byte[]? previewPixels, promotedPixels;
    private string? previewOwnerId;
    private bool previewPending;
    private Vector4 previewRect;
    private float previewRadius = 16, previewScrim = -1, previewOpacity = 1;
    private int currentArt;
    private volatile bool artworkPending = true;
    private bool artworkLoaded;
    private double fadeStart = double.NegativeInfinity;
    private float previousScrim = Openfy.Core.Ambient.ScrimMin, scrim = Openfy.Core.Ambient.ScrimMin, phase, speed;
    private volatile float lyricsScrim;
    private float scrimFrom;
    private long scrimStart;
    private readonly CancellationTokenSource cancellation = new();
    private readonly AutoResetEvent wake = new(false);
    private Task? rendering;
    private bool disposed;
    private volatile bool visible, reducedMotion;
    private volatile float width = 300, height = 200;
    private volatile float bass, mid, high;
    private int renderedWidth, renderedHeight;
    private volatile bool dirty = true;
    private double refresh = 60, fps, frames;
    private long fullscreenUntil;
    private string monitor = "";
    private bool otherFullscreen;
    private string? failure;
    private readonly Microsoft.UI.Dispatching.DispatcherQueueTimer policyTimer;
    public string Diagnostics => $"{monitor} · {refresh:0.##} Hz · objetivo {Target:0.##} FPS · real {fps:0.0} FPS · {(otherFullscreen || model.Settings.Force24 ? "límite 24 FPS" : "automático")}" + (failure == null ? "" : " · " + failure);
    public double Target { get; private set; }
    public double ActualFps => fps;
    public bool Failed => failure != null;
    /// <summary>Extra darkening toward the right edge, behind the lyrics column of the split layout.</summary>
    public float LyricsScrim { get => lyricsScrim; set => SetLyricsScrim(value, true); }
    /// <summary>Eases toward the new darkening over the Big Picture layout change (Immersive.LayoutMilliseconds) unless instant.</summary>
    public void SetLyricsScrim(float value, bool instant)
    {
        lock (GraphicsGate) {
            if (lyricsScrim == value) return;
            scrimFrom = instant ? value : CurrentLyricsScrim(Stopwatch.GetTimestamp()); lyricsScrim = value;
            scrimStart = instant ? 0 : Stopwatch.GetTimestamp(); dirty = true;
        }
        wake.Set();
    }
    private float CurrentLyricsScrim(long now)
    {
        if (scrimStart == 0) return lyricsScrim;
        float t = (float)Math.Clamp((now - scrimStart) / (double)Stopwatch.Frequency * 1000 / Openfy.Core.Immersive.LayoutMilliseconds, 0, 1);
        if (t >= 1) { scrimStart = 0; return lyricsScrim; }
        return scrimFrom + (lyricsScrim - scrimFrom) * t * t * (3 - 2 * t);
    }
    /// <summary>False when the scene shader did not compile; the player then keeps the ambient artwork behind the stack.</summary>
    public static bool ScenesAvailable => scenePixel != null;
    public static string? ScenesFailure => sceneFailure;
    public bool SceneMode => sceneMode;
    public void SetSceneMode(bool value)
    {
        lock (GraphicsGate)
        {
            if (sceneMode == value) return;
            sceneMode = value; dirty = true;
            if (value && device != null) RequestSceneShader();
        }
        wake.Set();
    }
    /// <summary>Cross-fades to the scene over Kinetic.SceneFadeMs unless instant (seeks within a fade start from the dominant scene).</summary>
    public void SetScene(string name, bool instant)
    {
        int next = Math.Max(0, Array.IndexOf(Kinetic.Scenes, name));
        lock (GraphicsGate)
        {
            if (instant || sceneTo < 0) { sceneFrom = sceneTo = next; sceneFadeStart = double.NegativeInfinity; scenePhase = SceneStillTime[Kinetic.Scenes[next]]; }
            else if (sceneTo != next)
            {
                if (SceneMix(lastDrawTime) >= .5f) sceneFrom = sceneTo;
                sceneTo = next; sceneFadeStart = lastDrawTime;
            }
            dirty = true;
        }
        wake.Set();
    }
    /// <summary>Vignette colour and the local darkening behind the kinetic stack (vertical centre, right edge, highlight ceiling), 0–1.</summary>
    public void SetSceneLook(Vector3 vignette, Vector3 scrim)
    {
        lock (GraphicsGate) { if (sceneVignette == vignette && sceneScrim == scrim) return; sceneVignette = vignette; sceneScrim = scrim; dirty = true; }
        wake.Set();
    }
    private float SceneMix(double time) => (float)Math.Clamp((time - sceneFadeStart) * 1000 / Kinetic.SceneFadeMs, 0, 1);
    public void SetPreview(byte[] pixels)
    {
        lock (GraphicsGate) { previewOwnerId ??= model.Current?.Entry.QueueId; previewPixels = pixels; previewPending = true; previewScrim = Openfy.Core.Ambient.Scrim(Openfy.Core.Ambient.MeanLuma(pixels)); previewOpacity = 1; dirty = true; }
        wake.Set();
    }
    public void PositionPreview(double x, double y, double w, double h, double radius = 16, double opacity = 1)
    {
        var next = new Vector4((float)x, (float)y, (float)w, (float)h);
        float op = (float)Math.Clamp(opacity, 0, 1);
        lock (GraphicsGate) {
            if (previewRect == next && previewRadius == (float)radius && previewOpacity == op) return;
            previewRect = next; previewRadius = (float)radius; previewOpacity = op; dirty = true;
        }
        wake.Set();
    }
    public void ClearPreview(bool promote = false)
    {
        lock (GraphicsGate) {
            if (promote && previewPixels != null) { promotedPixels = previewPixels; artworkPending = true; }
            else if (previewPixels != null) artworkPending = true;
            previewPixels = null; previewOwnerId = null; previewPending = false; previewScrim = -1; previewOpacity = 1; dirty = true;
        }
        wake.Set();
    }
    public ReactiveSurface(SwapChainPanel surface, Window owner, MainViewModel viewModel)
    {
        panel = surface; window = owner; model = viewModel;
        policyTimer = owner.DispatcherQueue.CreateTimer(); policyTimer.Interval = TimeSpan.FromSeconds(1); policyTimer.Tick += OnPolicyTick;
        panel.Loaded += OnLoaded;
        panel.SizeChanged += OnSizeChanged;
        ScenesReady += OnScenesReady;
        model.ArtworkChanged += OnArtwork;
        model.SettingsChanged += OnSettingsChanged;
        WindowsIntegration.AnimationsEnabledChanged += OnAnimationsChanged;
        WindowsIntegration.PresentationChanged += OnPresentation;
        WindowsIntegration.WatchPresentation();
        owner.AppWindow.Changed += OnWindowChanged;
    }
    private bool suspended;
    /// <summary>A closed player window is only hidden: stop its policy timer and the desktop-wide WinEvent hooks until it is shown again.</summary>
    public void Suspend()
    {
        if (disposed || suspended) return; suspended = true;
        policyTimer.Stop(); WindowsIntegration.PresentationChanged -= OnPresentation; WindowsIntegration.UnwatchPresentation();
        visible = false; fps = 0;
    }
    public void Resume()
    {
        if (disposed || !suspended) return; suspended = false;
        WindowsIntegration.PresentationChanged += OnPresentation; WindowsIntegration.WatchPresentation();
        if (rendering != null) policyTimer.Start();
        UpdatePolicy();
    }
    private void OnLoaded(object sender, RoutedEventArgs args) { if (disposed || rendering != null) return; try { Initialize(); UpdatePolicy(); if (!suspended) policyTimer.Start(); rendering = Task.Run(RenderLoop); } catch (Exception error) { failure = error.Message; Debug.WriteLine(error); } }
    private void OnSizeChanged(object sender, SizeChangedEventArgs args) { width = (float)Math.Max(1, panel.ActualWidth); height = (float)Math.Max(1, panel.ActualHeight); dirty = true; wake.Set(); }
    private void OnPolicyTick(Microsoft.UI.Dispatching.DispatcherQueueTimer sender, object args) => UpdatePolicy();
    private void OnWindowChanged(Microsoft.UI.Windowing.AppWindow sender, Microsoft.UI.Windowing.AppWindowChangedEventArgs args) => UpdatePolicy();
    // Keep the previous cover on screen while the next one is being prepared.
    private void OnArtwork() { if (model.ArtworkPending || previewPixels != null && previewOwnerId != model.Current?.Entry.QueueId) return; artworkPending = true; dirty = true; wake.Set(); }
    private void OnSettingsChanged() { if (!disposed && !suspended) UpdatePolicy(); }
    private void OnAnimationsChanged() => window.DispatcherQueue.TryEnqueue(() => { if (!disposed && !suspended) UpdatePolicy(); });
    private void OnPresentation() => window.DispatcherQueue.TryEnqueue(() => { if (!disposed) UpdatePolicy(); });
    private unsafe void Initialize()
    {
        lock (GraphicsGate)
        {
            if (device == null)
            {
                D3D11CreateDevice(null, DriverType.Hardware,
                    // One triangle per frame does not need the driver's own worker thread, which cost as much CPU as the UI thread.
                    DeviceCreationFlags.BgraSupport | DeviceCreationFlags.PreventInternalThreadingOptimizations, [FeatureLevel.Level_11_0], out device, out context).CheckError();
                using var protection = context.QueryInterface<ID3D11Multithread>();
                protection.SetMultithreadProtected(true);
                // Bytecode comes from ShaderCache, warmed at startup: compiling here blocked the UI thread for seconds.
                try {
                    var shaders = ShaderCache.CoreShaders.GetAwaiter().GetResult();
                    try { CreateCoreShaders(shaders.Vertex, shaders.Pixel); }
                    catch {
                        // A cached file the device rejects: drop it and use freshly compiled bytecode (about 75 ms).
                        ShaderCache.Discard("ambient-vs", Shader, "VS", "vs_5_0"); ShaderCache.Discard("ambient-ps", Shader, "PS", "ps_5_0");
                        CreateCoreShaders(ShaderCache.Compile("ambient-vs", Shader, "VS", "vs_5_0"), ShaderCache.Compile("ambient-ps", Shader, "PS", "ps_5_0"));
                    }
                    sampler = device.CreateSamplerState(new SamplerDescription(Filter.MinMagMipLinear, TextureAddressMode.Mirror, TextureAddressMode.Mirror, TextureAddressMode.Mirror));
                }
                catch {
                    // Leave no half-built device behind: the next window must retry instead of drawing with null shaders.
                    vertex?.Dispose(); vertex = null; pixel?.Dispose(); pixel = null; sampler?.Dispose(); sampler = null;
                    context?.Dispose(); context = null; device?.Dispose(); device = null;
                    throw;
                }
            }
            // «Escenas» falls back to the ambient background until its shader arrives (DrawsScene checks scenePixel).
            if (!usesDevice) { usesDevice = true; deviceUsers++; }
            if (sceneMode) RequestSceneShader();
            sceneConstants = device.CreateBuffer((uint)Marshal.SizeOf<SceneConstants>(), BindFlags.ConstantBuffer, ResourceUsage.Default);
            for (int i = 0; i < 3; i++)
            {
                artTextures[i] = device.CreateTexture2D(new Texture2DDescription(Format.B8G8R8A8_UNorm, Openfy.Core.Ambient.TextureSize, Openfy.Core.Ambient.TextureSize, 1, 0,
                    BindFlags.ShaderResource | BindFlags.RenderTarget, ResourceUsage.Default, CpuAccessFlags.None, 1, 0, ResourceOptionFlags.GenerateMips));
                artViews[i] = device.CreateShaderResourceView(artTextures[i]!);
                Upload(i, Openfy.Core.Ambient.PaletteTexture(model.Palette));
            }
            using var factory = CreateDXGIFactory2<IDXGIFactory2>(false);
            var description = new SwapChainDescription1 { Width = 300, Height = 200, Format = Format.B8G8R8A8_UNorm,
                BufferCount = 2, BufferUsage = Usage.RenderTargetOutput, SampleDescription = new(1, 0),
                Scaling = Scaling.Stretch, SwapEffect = SwapEffect.FlipSequential, AlphaMode = AlphaMode.Ignore,
                Flags = SwapChainFlags.FrameLatencyWaitableObject };
            using var initial = factory.CreateSwapChainForComposition(device, description);
            swap = initial.QueryInterface<IDXGISwapChain2>(); swap.MaximumFrameLatency = 1;
            Attach(swap.NativePointer);
            constants = device.CreateBuffer((uint)Marshal.SizeOf<Constants>(), BindFlags.ConstantBuffer, ResourceUsage.Default);
            width = (float)Math.Max(1, panel.ActualWidth); height = (float)Math.Max(1, panel.ActualHeight);
        }
    }
    // Caller holds GraphicsGate.
    private static void CreateCoreShaders(byte[] vs, byte[] ps)
    {
        vertex?.Dispose(); vertex = null; pixel?.Dispose(); pixel = null;
        vertex = device!.CreateVertexShader(vs); pixel = device.CreatePixelShader(ps);
    }
    // Caller holds GraphicsGate. The driver keeps tens of MiB per device; the next player recreates it from cached bytecode.
    private static void ReleaseDevice()
    {
        vertex?.Dispose(); vertex = null; pixel?.Dispose(); pixel = null; scenePixel?.Dispose(); scenePixel = null;
        sampler?.Dispose(); sampler = null; sceneRequested = false;
        context?.Dispose(); context = null; device?.Dispose(); device = null;
    }
    // Caller holds GraphicsGate. Other players share the same device and shader.
    private static void RequestSceneShader()
    {
        if (sceneRequested) return;
        sceneRequested = true;
        var timer = Stopwatch.StartNew();
        ShaderCache.SceneShaderBytecode.ContinueWith(result => CreateScenePixel(result, timer), TaskScheduler.Default);
    }

    private static void CreateScenePixel(Task<byte[]> bytecode, Stopwatch timer)
    {
        byte[]? bytes = null; Exception? error = null;
        try { bytes = bytecode.GetAwaiter().GetResult(); } catch (Exception compile) { error = compile; }
        for (int attempt = 0; bytes != null && attempt < 2; attempt++)
        {
            lock (GraphicsGate)
            {
                if (device == null || scenePixel != null) return;
                try { scenePixel = device.CreatePixelShader(bytes); error = null; break; }
                catch (Exception rejected) { error = rejected; }
            }
            if (attempt > 0) break;
            // A cached file the device rejects: compile from source once, outside the gate (it takes seconds).
            ShaderCache.Discard("scenes-ps", SceneShader.Source, "PS", "ps_5_0");
            try { bytes = ShaderCache.Compile("scenes-ps", SceneShader.Source, "PS", "ps_5_0"); } catch (Exception compile) { error = compile; bytes = null; }
        }
        if (error != null) {
            lock (GraphicsGate) sceneFailure = error.Message;
            Debug.WriteLine("Scenes shader: " + error);
            SessionLog.Write("graphics.scenes-shader", "failed", elapsedMs: timer.Elapsed.TotalMilliseconds, error: error);
        }
        else SessionLog.Write("graphics.scenes-shader", "ready", elapsedMs: timer.Elapsed.TotalMilliseconds);
        ScenesReady?.Invoke();
    }
    private void OnScenesReady() { if (disposed) return; dirty = true; try { wake.Set(); } catch (ObjectDisposedException) { } }
    private unsafe void Attach(nint value)
    {
        nint inspectable = WinRT.MarshalInspectable<object>.FromManaged(panel);
        var iid = new Guid("63aad0b8-7c24-40ff-85a8-640d944cc325");
        try {
            Marshal.ThrowExceptionForHR(Marshal.QueryInterface(inspectable, in iid, out nint native));
            try { var table = *(nint**)native; var attach = (delegate* unmanaged[Stdcall]<nint, nint, int>)table[3]; Marshal.ThrowExceptionForHR(attach(native, value)); }
            finally { Marshal.Release(native); }
        } finally { Marshal.Release(inspectable); }
    }
    private void UpdatePolicy()
    {
        if (disposed || suspended) return;
        try
        {
            var display = WindowsIntegration.Display(WindowsIntegration.Handle(window));
            monitor = display.Name; refresh = display.Hz;
            bool previousVisible = visible;
            double previousTarget = Target;
            visible = WindowsIntegration.Visible(WindowsIntegration.Handle(window)); reducedMotion = !WindowsIntegration.AnimationsEnabled;
            if (WindowsIntegration.OtherFullscreen()) fullscreenUntil = Stopwatch.GetTimestamp() + 2 * Stopwatch.Frequency;
            otherFullscreen = Stopwatch.GetTimestamp() < fullscreenUntil;
            Target = Openfy.Core.RenderPolicy.Target(refresh, visible, model.Playing, model.Settings.Effects, reducedMotion, otherFullscreen, model.Settings.Force24);
            if (Target == 0) fps = 0;
            if (previousVisible != visible || previousTarget != Target) dirty = true;
            wake.Set();
        }
        catch { refresh = 60; }
    }
    private void RenderLoop()
    {
        var clock = Stopwatch.StartNew(); double last = 0, measuredAt = 0;
        using var latency = new NativeWaitHandle(new(swap!.FrameLatencyWaitableObject, true));
        using var pacing = new NativeWaitHandle(CreateWaitableTimerEx(0, null, 2, 0x1F0003));
        var frameWait = new WaitHandle[] { latency, cancellation.Token.WaitHandle };
        var paceWait = new WaitHandle[] { pacing, cancellation.Token.WaitHandle };
        try
        {
            while (!cancellation.IsCancellationRequested)
            {
                double targetFps = Openfy.Core.RenderPolicy.Target(refresh, visible, model.Playing, model.Settings.Effects, reducedMotion, otherFullscreen, model.Settings.Force24);
                Target = targetFps;
                if (!visible || targetFps == 0 && !dirty) { wake.WaitOne(); continue; }
                double now = clock.Elapsed.TotalSeconds;
                // Composition swap chains can accept frames faster than their monitor.
                // Bound submission explicitly, using a high-resolution kernel timer
                // rather than the managed timer quantum. Present still requests VSync.
                if (targetFps > 0)
                {
                    double remaining = 1 / targetFps - (now - last);
                    if (remaining > .0001) {
                        long due = -(long)Math.Ceiling(remaining * 10_000_000);
                        SetWaitableTimer(pacing.SafeWaitHandle, ref due, 0, 0, 0, false);
                        if (WaitHandle.WaitAny(paceWait) == 1) break;
                    }
                }
                if (WaitHandle.WaitAny(frameWait, 1000) == 1) break;
                now = clock.Elapsed.TotalSeconds;
                dirty = false; Draw((float)now, targetFps > 0, (float)(now - last)); last = now;
                frames++;
                if (now - measuredAt >= 1) { fps = frames / (now - measuredAt); frames = 0; measuredAt = now; }
                if (targetFps == 0) fps = 0;
            }
        }
        catch (Exception error) { failure = error.Message; Debug.WriteLine("Renderer: " + error); }
    }
    private void Draw(float time, bool reactive, float elapsed)
    {
        lock (GraphicsGate)
        {
            if (swap == null || device == null || context == null) return;
            bool scenes = DrawsScene;
            // The ambient image is soft by design; scene strokes need the sharper 1080p cap of the web renderer.
            float scale = scenes ? Math.Min(1, Math.Min(1920 / width, 1080 / height)) : Math.Min(1, Math.Min(1280 / width, 720 / height));
            int w = Math.Max(1, (int)(width * scale)), h = Math.Max(1, (int)(height * scale));
            if (w != renderedWidth || h != renderedHeight)
            {
                context.ClearState(); target?.Dispose();
                swap.ResizeBuffers(2, (uint)w, (uint)h, Format.B8G8R8A8_UNorm, SwapChainFlags.FrameLatencyWaitableObject).CheckError();
                using var back = swap.GetBuffer<ID3D11Texture2D>(0); target = device.CreateRenderTargetView(back);
                swap.MatrixTransform = Matrix3x2.CreateScale(width / w, height / h);
                renderedWidth = w; renderedHeight = h;
            }
            var analysis = model.Engine.Analyzer.At(model.Engine.Position);
            float step = Math.Clamp(elapsed, 0, .1f);
            float Envelope(float value, float target) => value + (target - value) * (1 - MathF.Exp(-Math.Clamp(elapsed, .001f, .1f) / (target > value ? .06f : .26f)));
            if (!reactive && (reducedMotion || !model.Settings.Effects)) {
                bass = mid = high = speed = 0;
            } else {
                bass = Envelope(bass, reactive ? analysis.Bass : 0);
                mid = Envelope(mid, reactive ? analysis.Mid : 0);
                high = Envelope(high, reactive ? analysis.High : 0);
                // Motion is a phase that only advances while reactive, so pausing freezes it instead of snapping back.
                float speedTau = reactive ? .6f : .16f;
                speed += ((reactive ? 1 : 0) - speed) * (1 - MathF.Exp(-step / speedTau));
                phase += step * speed * Openfy.Core.Ambient.MotionSpeed * (1 + mid * .6f);
                if (!reactive) {
                    if (bass > .005f || mid > .005f || high > .005f || speed > .005f) dirty = true;
                    else bass = mid = high = speed = 0;
                }
            }
            if (previewPending) { previewPending = false; Upload(2, previewPixels!); }
            if (artworkPending)
            {
                artworkPending = false;
                var pixels = promotedPixels ?? model.AmbientPixels ?? Openfy.Core.Ambient.PaletteTexture(model.Palette);
                currentArt ^= 1; Upload(currentArt, pixels);
                float currentFade = Openfy.Core.Ambient.Fade(time - fadeStart);
                float activeScrim = previousScrim + (scrim - previousScrim) * currentFade;
                scrim = Openfy.Core.Ambient.Scrim(Openfy.Core.Ambient.MeanLuma(pixels));
                bool instant = promotedPixels != null || !artworkLoaded || reducedMotion || !model.Settings.Effects;
                previousScrim = instant ? scrim : activeScrim;
                promotedPixels = null;
                fadeStart = instant ? double.NegativeInfinity : time; artworkLoaded = true;
            }
            float mix = Openfy.Core.Ambient.Fade(time - fadeStart);
            if (mix < 1) dirty = true;
            float lookScrim = previousScrim + (scrim - previousScrim) * mix;
            float lyricsShade = CurrentLyricsScrim(Stopwatch.GetTimestamp());
            if (scrimStart != 0) dirty = true;
            var data = new Constants { Values = new(phase, bass, mid, high), Look = new(width / height, mix, lookScrim, lyricsShade),
                Grading = new(Openfy.Core.Ambient.LumaFloor, Openfy.Core.Ambient.LumaCeiling, Openfy.Core.Ambient.Saturation, Openfy.Core.Ambient.TextureSize),
                PreviewRect = previewRect, PreviewLook = new(width, height, previewRadius, previewScrim), PreviewExtra = new(previewOpacity, 0, 0, 0) };
            context.UpdateSubresource(data, constants!);
            lastDrawTime = time;
            if (scenes)
            {
                if (reactive) scenePhase += step;
                float sceneMix = SceneMix(time);
                if (sceneMix < 1) dirty = true;
                context.UpdateSubresource(new SceneConstants {
                    A = new(scenePhase, bass, mid, high), B = new(w, h, sceneMix, sceneFrom),
                    C = new(sceneVignette, Math.Max(0, sceneTo)), D = new(sceneScrim, 0) }, sceneConstants!);
            }
            Bind(target!, w, h);
            context.Draw(3, 0);
        }
        // A Present can wait for a display; never hold the shared device gate
        // while waiting, otherwise one monitor serializes every other surface.
        if (!cancellation.IsCancellationRequested) swap?.Present(1, PresentFlags.None).CheckError();
    }
    // Caller holds GraphicsGate.
    private bool DrawsScene => sceneMode && scenePixel != null && sceneConstants != null;
    // Caller holds GraphicsGate.
    private void Bind(ID3D11RenderTargetView view, int w, int h)
    {
        context!.OMSetRenderTargets(view); context.RSSetViewport(new Viewport(0, 0, w, h));
        context.IASetPrimitiveTopology(PrimitiveTopology.TriangleList);
        if (DrawsScene) { context.VSSetShader(vertex); context.PSSetShader(scenePixel); context.PSSetConstantBuffer(0, sceneConstants); return; }
        context.VSSetShader(vertex); context.PSSetShader(pixel); context.PSSetConstantBuffer(0, constants);
        context.PSSetShaderResources(0, [artViews[currentArt ^ 1]!, artViews[currentArt]!, artViews[2]!]); context.PSSetSampler(0, sampler);
    }
    /// <summary>
    /// Opt-in QA readback (--visual-players): renders the last frame's state into an offscreen target, since a
    /// flip-model swap chain's presented buffer cannot be read back. Returns BGRA rows at the render resolution.
    /// </summary>
    public byte[]? CaptureFrame(out int w, out int h)
    {
        lock (GraphicsGate)
        {
            w = renderedWidth; h = renderedHeight;
            if (device == null || context == null || constants == null || w == 0 || h == 0) return null;
            using var texture = device.CreateTexture2D(new Texture2DDescription(Format.B8G8R8A8_UNorm, (uint)w, (uint)h, 1, 1, BindFlags.RenderTarget));
            using var view = device.CreateRenderTargetView(texture);
            Bind(view, w, h); context.Draw(3, 0);
            using var staging = device.CreateTexture2D(new Texture2DDescription(Format.B8G8R8A8_UNorm, (uint)w, (uint)h, 1, 1, BindFlags.None, ResourceUsage.Staging, CpuAccessFlags.Read));
            context.CopyResource(staging, texture);
            var map = context.Map(staging, 0, MapMode.Read);
            try
            {
                var pixels = new byte[w * h * 4];
                for (int y = 0; y < h; y++) Marshal.Copy(map.DataPointer + (nint)(y * map.RowPitch), pixels, y * w * 4, w * 4);
                return pixels;
            }
            finally { context.Unmap(staging, 0); dirty = true; wake.Set(); }
        }
    }
    // Caller holds GraphicsGate.
    private void Upload(int slot, byte[] pixels)
    {
        context!.UpdateSubresource(pixels, artTextures[slot]!, 0, Openfy.Core.Ambient.TextureSize * 4, 0);
        context.GenerateMips(artViews[slot]!);
    }
    [StructLayout(LayoutKind.Sequential)] private struct Constants { public Vector4 Values, Look, Grading, PreviewRect, PreviewLook, PreviewExtra; }
    // SceneShader cbuffer: A=(time,bass,mid,high) B=(width,height,mix,from) C=(vignette.rgb,to) D=(scrim centre,right,ceiling,0).
    [StructLayout(LayoutKind.Sequential)] private struct SceneConstants { public Vector4 A, B, C, D; }
    private sealed class NativeWaitHandle : WaitHandle { public NativeWaitHandle(Microsoft.Win32.SafeHandles.SafeWaitHandle handle) { SafeWaitHandle = handle; } }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] private static extern Microsoft.Win32.SafeHandles.SafeWaitHandle CreateWaitableTimerEx(nint attributes, string? name, uint flags, uint access);
    [DllImport("kernel32.dll", SetLastError = true)] [return: MarshalAs(UnmanagedType.Bool)] private static extern bool SetWaitableTimer(Microsoft.Win32.SafeHandles.SafeWaitHandle timer, ref long due, int period, nint completion, nint argument, bool resume);
    public void Dispose()
    {
        if (disposed) return; disposed = true;
        cancellation.Cancel(); wake.Set(); policyTimer.Stop(); model.ArtworkChanged -= OnArtwork;
        model.SettingsChanged -= OnSettingsChanged; WindowsIntegration.AnimationsEnabledChanged -= OnAnimationsChanged;
        panel.Loaded -= OnLoaded; panel.SizeChanged -= OnSizeChanged; ScenesReady -= OnScenesReady; window.AppWindow.Changed -= OnWindowChanged; policyTimer.Tick -= OnPolicyTick;
        if (!suspended) { WindowsIntegration.PresentationChanged -= OnPresentation; WindowsIntegration.UnwatchPresentation(); }
        rendering?.GetAwaiter().GetResult();
        if (swap != null) Attach(0);
        lock (GraphicsGate) {
            context?.ClearState(); target?.Dispose(); constants?.Dispose(); sceneConstants?.Dispose();
            foreach (var view in artViews) view?.Dispose();
            foreach (var texture in artTextures) texture?.Dispose();
            context?.Flush();
            swap?.Dispose(); swap = null; context?.Flush();
            if (usesDevice) { usesDevice = false; if (--deviceUsers == 0) ReleaseDevice(); }
        }
        cancellation.Dispose(); wake.Dispose();
    }
    // Twin of the GLSL in app/lib/ambient-gl.ts. Grading constants come from Openfy.Core.Ambient
    // (tests/fixtures/ambient-contract.json). v=(phase,bass,mid,high) look=(aspect,mix,scrim,lyricsScrim)
    // grading=(floor,ceiling,saturation,textureSize).
    internal const string Shader = """
    cbuffer Settings : register(b0) { float4 v; float4 look; float4 grading; float4 previewRect; float4 previewLook; float4 previewExtra; };
    Texture2D previousArt : register(t0); Texture2D currentArt : register(t1); Texture2D previewArt : register(t2); SamplerState mirror : register(s0);
    struct Vertex { float4 p : SV_POSITION; float2 uv : TEXCOORD; };
    Vertex VS(uint id : SV_VertexID) { Vertex o; o.uv=float2((id<<1)&2,id&2); o.p=float4(o.uv*float2(2,-2)+float2(-1,1),0,1); return o; }
    float hash(float2 p) { return frac(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }
    float noise(float2 p) { float2 i = floor(p), f = frac(p), u = f * f * (3 - 2 * f); return lerp(lerp(hash(i), hash(i + float2(1, 0)), u.x), lerp(hash(i + float2(0, 1)), hash(i + 1), u.x), u.y); }
    float fbm(float2 p) { return noise(p) * .65 + noise(p * 2.03 + 17.1) * .35; }
    float2 spin(float2 p, float a) { float s = sin(a), c = cos(a); return float2(c * p.x - s * p.y, s * p.x + c * p.y); }
    float3 tap(Texture2D art, float2 at, float lod) { float res = grading.w / exp2(lod); float2 x = at * res + .5, i = floor(x), f = x - i; f = f * f * (3 - 2 * f); return art.SampleLevel(mirror, (i + f - .5) / res, lod).rgb; }
    float3 sampleArt(Texture2D art, float2 a, float2 b) { return (tap(art, a, 2) + tap(art, b, 3)) * .5; }
    float3 grade(float3 c) { float l = dot(c, float3(.2126, .7152, .0722)); return saturate(lerp(grading.x, grading.y, l) + (c - l) * grading.z); }
    float4 PS(Vertex i) : SV_TARGET {
      float2 p = (i.uv * 2 - 1) * float2(look.x, 1) / max(1, look.x * .8);
      float t = v.x, w = .62 + v.y * .45;
      p /= 1 + v.y * .05;
      float2 q = p + w * (float2(fbm(p * 1.3 + t * .11), fbm(p * 1.3 + float2(5.2, 1.3) - t * .09)) - .5);
      q += w * .6 * (float2(fbm(q * 2.1 - t * .07 + 3.7), fbm(q * 2.1 + t * .08 + 9.1)) - .5);
      float2 a = spin(q, t * .07) / 1.6 * .5 + .5, b = spin(q, -t * .05 + 1.7) / 2.2 * .5 + .5;
      float3 c = lerp(sampleArt(previousArt, a, b), sampleArt(currentArt, a, b), look.y);
      c = grade(c) * (.96 + v.w * .08);
      c *= 1 - saturate(look.z + look.w * smoothstep(.15, .85, i.uv.x));
      if (previewLook.w >= 0) {
        float2 d = abs(i.uv * previewLook.xy - previewRect.xy - previewRect.zw * .5) - previewRect.zw * .5 + previewLook.z;
        float edge = length(max(d, 0)) + min(max(d.x, d.y), 0) - previewLook.z;
        float3 next = grade(sampleArt(previewArt, a, b)) * (.96 + v.w * .08) * (1 - previewLook.w);
        c = lerp(c, next, (1 - smoothstep(-1, 1, edge)) * saturate(previewExtra.x));
      }
      c += (hash(i.p.xy) + hash(i.p.xy + 19.19) - 1) / 255;
      return float4(saturate(c), 1);
    }
    """;
}
