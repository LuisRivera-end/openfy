using System.Buffers.Binary;
using System.Globalization;
using System.Net;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.Web.WebView2.Core;
using Openfy.Core;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;
using Windows.Storage;
using Windows.Storage.Pickers;
using Windows.UI;

namespace Openfy.Windows.Views;

/// <summary>
/// Ephemeral, on-demand WebView2 host for the shared recap-player bundle.
/// Created only while the Recap overlay is open and closed immediately on dispose.
/// </summary>
internal sealed partial class RecapWebViewHost : IDisposable
{
    private const string VirtualHost = "recap.openfy.local";
    private const string VirtualOrigin = "https://recap.openfy.local";
    private const string EntryUrl = VirtualOrigin + "/index.html";

    private readonly MainWindow window;
    private readonly MainViewModel model;
    private readonly RecapSummary summary;
    private readonly bool checkMode;
    private readonly Action onClose;
    private readonly Action<string> showNotice;
    private readonly Control? previousFocus;
    private readonly DispatcherQueue dispatcher;
    private readonly TaskCompletionSource<bool> readyTcs = new(TaskCreationOptions.RunContinuationsAsynchronously);

    private WebView2? webView;
    private CoreWebView2? core;
    private string playerDir = "";
    private TaskCompletionSource<RecapSlideChangedMessage>? pendingSlideWaiter;
    private int pendingSlideExpectedIndex = -1;
    private bool disposed;
    private readonly CancellationTokenSource lifetime = new();
    private FileStream? export;
    private string? exportName;
    private bool ready;
    private bool initialized;

    public Grid Root { get; }
    public RecapSummary Summary => summary;

    [GeneratedRegex(@"^/api/motion/[a-f0-9]{64}\.mp4$")]
    private static partial Regex MotionPathPattern();

    public RecapWebViewHost(
        MainWindow window,
        MainViewModel model,
        RecapSummary summary,
        bool checkMode,
        Control? previousFocus,
        Action onClose,
        Action<string> showNotice)
    {
        this.window = window;
        this.model = model;
        this.summary = summary;
        this.checkMode = checkMode;
        this.previousFocus = previousFocus;
        this.onClose = onClose;
        this.showNotice = showNotice;
        dispatcher = window.DispatcherQueue;

        Root = new Grid
        {
            Background = new SolidColorBrush(Color.FromArgb(255, 9, 9, 11)),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch,
            IsTabStop = false,
        };
        AutomationProperties.SetName(Root, I18n.T("recap.title"));
        AutomationProperties.SetAutomationId(Root, "recap-overlay");
        Canvas.SetZIndex(Root, 120);
    }

    public async Task<bool> StartAsync()
    {
        if (disposed || initialized) return false;
        initialized = true;

        string resolvedPlayerDir = ResolveRecapPlayerDirectory();
        if (!File.Exists(Path.Combine(resolvedPlayerDir, "index.html")) || !File.Exists(Path.Combine(resolvedPlayerDir, "recap-player.js")))
        {
            SessionLog.Write("recap.webview", "failed", "missing-bundle", error: new FileNotFoundException("Falta Assets/RecapPlayer/index.html o recap-player.js", resolvedPlayerDir));
            showNotice(I18n.T("recap.states.loadError"));
            readyTcs.TrySetResult(false);
            return false;
        }
        playerDir = Path.GetFullPath(resolvedPlayerDir);

        string userDataDir = Path.Combine(MainViewModel.StateDirectory(), "recap-webview");
        try
        {
            Directory.CreateDirectory(userDataDir);

            var view = new WebView2
            {
                DefaultBackgroundColor = Color.FromArgb(255, 9, 9, 11),
                HorizontalAlignment = HorizontalAlignment.Stretch,
                VerticalAlignment = VerticalAlignment.Stretch,
            };
            webView = view;
            Root.Children.Add(view);

            var env = await CoreWebView2Environment.CreateWithOptionsAsync(
                browserExecutableFolder: null,
                userDataFolder: userDataDir,
                options: null);
            await view.EnsureCoreWebView2Async(env);
            if (disposed)
            {
                DisposeWebView();
                return false;
            }

            var webCore = view.CoreWebView2
                ?? throw new InvalidOperationException("No se pudo inicializar CoreWebView2.");
            core = webCore;

            ConfigureSettings(webCore);
            // Serve static assets, /artwork, and /motion directly via WebResourceRequested instead of
            // SetVirtualHostNameToFolderMapping, which resolves inside Chromium before WebResourceRequested fires.
            webCore.AddWebResourceRequestedFilter(VirtualOrigin + "/*", CoreWebView2WebResourceContext.All);

            webCore.NavigationStarting += OnNavigationStarting;
            webCore.NewWindowRequested += OnNewWindowRequested;
            webCore.WebMessageReceived += OnWebMessageReceived;
            webCore.WebResourceRequested += OnWebResourceRequested;
            webCore.ProcessFailed += OnProcessFailed;

            model.RecapAudio.StateChanged += OnAudioStateChanged;
            webCore.Navigate(EntryUrl);
            view.Focus(FocusState.Programmatic);
            return true;
        }
        catch (Exception error)
        {
            SessionLog.Write("recap.webview", "failed", "init", error: error);
            DisposeWebView();
            showNotice(I18n.T("recap.states.loadError"));
            readyTcs.TrySetResult(false);
            return false;
        }
    }

    public async Task<bool> WaitUntilReadyAsync(int timeoutMs = 15_000)
    {
        if (ready) return true;
        var completed = await Task.WhenAny(readyTcs.Task, Task.Delay(timeoutMs));
        return completed == readyTcs.Task && await readyTcs.Task;
    }

    public void SendCommand(RecapCommand command)
    {
        if (disposed || !ready) return;
        PostMessage(new RecapCommandMessage(command));
    }

    public void SetPaused(bool paused, string reason = "host")
    {
        if (disposed || !ready) return;
        PostMessage(new RecapSetPausedMessage(paused, reason));
    }

    public async Task<RecapSlideChangedMessage?> SeekSlideForCheckAsync(
        int index,
        bool settled,
        bool animateEntrance = false,
        int timeoutMs = 8_000)
    {
        if (disposed) return null;
        if (!await WaitUntilReadyAsync()) return null;

        var tcs = new TaskCompletionSource<RecapSlideChangedMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
        pendingSlideExpectedIndex = index;
        pendingSlideWaiter = tcs;

        PostMessage(new RecapCommandMessage(new RecapSeekSlideCommand(index, settled, animateEntrance)));
        var completed = await Task.WhenAny(tcs.Task, Task.Delay(timeoutMs));
        if (ReferenceEquals(pendingSlideWaiter, tcs))
        {
            pendingSlideWaiter = null;
            pendingSlideExpectedIndex = -1;
        }
        return completed == tcs.Task ? await tcs.Task : null;
    }

    public async Task<double> ProbeActiveSceneOpacityAsync()
    {
        if (disposed || core == null) return 0;
        try
        {
            string raw = await core.ExecuteScriptAsync(
                "(() => { const el = document.querySelector('.rc-scene-layer > :last-child'); if (!el) return 0; const st = getComputedStyle(el); if (st.visibility === 'hidden' || st.display === 'none') return 0; return parseFloat(st.opacity) || 0; })()");
            if (double.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out double value))
                return value;
        }
        catch (Exception error)
        {
            SessionLog.Write("recap.webview", "failed", "probe-opacity", error: error);
        }
        return 0;
    }

    public async Task<(int Width, int Height)> CapturePreviewPngAsync(string path)
    {
        if (disposed || core == null)
            throw new InvalidOperationException("La vista de Tu resumen no está disponible.");

        string fullPath = Path.GetFullPath(path);
        string? dir = Path.GetDirectoryName(fullPath);
        if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);

        await using (var fs = new FileStream(fullPath, FileMode.Create, FileAccess.ReadWrite, FileShare.None))
        using (var ras = fs.AsRandomAccessStream())
        {
            await core.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png, ras);
            await ras.FlushAsync();
        }

        byte[] header = new byte[24];
        await using (var check = File.OpenRead(fullPath))
        {
            int read = await check.ReadAsync(header);
            if (read == 24 && header[0] == 0x89 && header[1] == 0x50 && header[2] == 0x4E && header[3] == 0x47)
            {
                int width = BinaryPrimitives.ReadInt32BigEndian(header.AsSpan(16, 4));
                int height = BinaryPrimitives.ReadInt32BigEndian(header.AsSpan(20, 4));
                return (width, height);
            }
        }
        return (0, 0);
    }

    public void RestoreFocus()
    {
        try
        {
            if (previousFocus != null && previousFocus.IsLoaded)
                previousFocus.Focus(FocusState.Programmatic);
        }
        catch { }
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        lifetime.Cancel();
        export?.Dispose();
        readyTcs.TrySetResult(false);
        pendingSlideWaiter?.TrySetCanceled();
        pendingSlideWaiter = null;
        model.RecapAudio.StateChanged -= OnAudioStateChanged;
        if (!checkMode)
            _ = model.RecapAudio.StopAsync();
        DisposeWebView();
    }

    private void DisposeWebView()
    {
        var webCore = core;
        core = null;
        if (webCore != null)
        {
            try { webCore.NavigationStarting -= OnNavigationStarting; } catch { }
            try { webCore.NewWindowRequested -= OnNewWindowRequested; } catch { }
            try { webCore.WebMessageReceived -= OnWebMessageReceived; } catch { }
            try { webCore.WebResourceRequested -= OnWebResourceRequested; } catch { }
            try { webCore.ProcessFailed -= OnProcessFailed; } catch { }
        }

        var view = webView;
        webView = null;
        if (view != null)
        {
            Root.Children.Remove(view);
            try { view.Close(); } catch { }
        }
    }

    private string ResolveRecapPlayerDirectory()
    {
        string bundled = Path.Combine(AppContext.BaseDirectory, "Assets", "RecapPlayer");
        if (File.Exists(Path.Combine(bundled, "index.html")) && File.Exists(Path.Combine(bundled, "recap-player.js")))
            return bundled;

        if (!string.IsNullOrWhiteSpace(model.Host.Root))
        {
            string workspace = Path.Combine(model.Host.Root, "desktop", "Openfy.Windows", "Assets", "RecapPlayer");
            if (File.Exists(Path.Combine(workspace, "index.html")) && File.Exists(Path.Combine(workspace, "recap-player.js")))
                return workspace;
        }
        return bundled;
    }

    private static void ConfigureSettings(CoreWebView2 webCore)
    {
        var settings = webCore.Settings;
        settings.IsStatusBarEnabled = false;
        settings.IsZoomControlEnabled = false;
        settings.IsPinchZoomEnabled = false;
        settings.IsSwipeNavigationEnabled = false;
        settings.AreDefaultScriptDialogsEnabled = false;
        settings.IsWebMessageEnabled = true;
#if DEBUG
        settings.AreDevToolsEnabled = true;
        settings.AreDefaultContextMenusEnabled = true;
#else
        settings.AreDevToolsEnabled = false;
        settings.AreDefaultContextMenusEnabled = false;
        settings.AreBrowserAcceleratorKeysEnabled = false;
#endif
    }

    private void OnNavigationStarting(CoreWebView2 sender, CoreWebView2NavigationStartingEventArgs args)
    {
        if (string.IsNullOrEmpty(args.Uri)) { args.Cancel = true; return; }
        if (string.Equals(args.Uri, "about:blank", StringComparison.OrdinalIgnoreCase)) return;
        if (!Uri.TryCreate(args.Uri, UriKind.Absolute, out var uri)
            || !string.Equals(uri.Scheme, "https", StringComparison.OrdinalIgnoreCase)
            || !string.Equals(uri.Host, VirtualHost, StringComparison.OrdinalIgnoreCase))
        {
            args.Cancel = true;
        }
    }

    private static void OnNewWindowRequested(CoreWebView2 sender, CoreWebView2NewWindowRequestedEventArgs args)
    {
        args.Handled = true;
    }

    private void OnProcessFailed(CoreWebView2 sender, CoreWebView2ProcessFailedEventArgs args)
    {
        SessionLog.Write("recap.webview", "failed", args.ProcessFailedKind.ToString());
        if (disposed) return;
        dispatcher.TryEnqueue(() =>
        {
            if (disposed) return;
            showNotice(I18n.T("recap.states.loadError"));
            onClose();
        });
    }

    private void OnAudioStateChanged()
    {
        if (disposed || !ready) return;
        bool muted = model.RecapAudio.Muted;
        PostMessage(new RecapAudioStateMessage(
            Started: !checkMode,
            Muted: muted,
            Playing: !checkMode && !muted));
    }

    private void PostMessage(RecapHostToPlayerMessage message)
    {
        var webCore = core;
        if (disposed || webCore == null) return;
        try
        {
            string json = RecapBridge.SerializeHostMessage(message);
            webCore.PostWebMessageAsJson(json);
        }
        catch (Exception error)
        {
            SessionLog.Write("recap.bridge.send", "failed", message.Type, error: error);
        }
    }

    private void OnWebMessageReceived(CoreWebView2 sender, CoreWebView2WebMessageReceivedEventArgs args)
    {
        if (disposed) return;
        string? raw = null;
        try { raw = args.TryGetWebMessageAsString(); } catch { }
        if (string.IsNullOrEmpty(raw))
        {
            raw = args.WebMessageAsJson;
            if (!string.IsNullOrEmpty(raw) && raw.StartsWith('"'))
            {
                try { raw = JsonSerializer.Deserialize<string>(raw); } catch { }
            }
        }
        if (string.IsNullOrEmpty(raw) || !RecapBridge.TryParsePlayerMessage(raw, out var message) || message == null)
        {
            SessionLog.Write("recap.bridge.recv", "failed", "invalid-message");
            return;
        }

        HandlePlayerMessage(message);
    }

    private void HandlePlayerMessage(RecapPlayerToHostMessage message)
    {
        switch (message)
        {
            case RecapReadyMessage:
                ready = true;
                var init = new RecapInitMessage(new RecapInitPayload(
                    Summary: summary,
                    Locale: I18n.CurrentLocale,
                    Platform: "windows",
                    ReducedMotion: !MotionUi.RichMotion,
                    SafeArea: new RecapSafeAreaInsets(0, 0, 0, 0),
                    InitialSlideIndex: 0,
                    InitialPaused: checkMode,
                    AudioStarted: !checkMode,
                    AudioMuted: model.RecapAudio.Muted,
                    Capabilities: new RecapCapabilities(
                        Share: true,
                        MotionArt: model.Settings.MotionArt,
                        Audio: true,
                        KeyboardHints: true)));
                PostMessage(init);
                readyTcs.TrySetResult(true);
                break;

            case RecapSlideChangedMessage slide:
                if (pendingSlideWaiter is { } waiter && (pendingSlideExpectedIndex < 0 || slide.Index == pendingSlideExpectedIndex))
                    waiter.TrySetResult(slide);
                if (!checkMode)
                    _ = model.RecapAudio.PlayAsync(slide.TrackKey, slide.ContiguousDwellMs > 0 ? slide.ContiguousDwellMs : null, slide.Cue, slide.PositionMs);
                break;

            case RecapPlaybackPausedMessage paused:
                if (!checkMode)
                {
                    if (paused.Paused) model.RecapAudio.Pause();
                    else model.RecapAudio.Resume();
                }
                break;

            case RecapToggleMuteMessage:
                model.RecapAudio.ToggleMute();
                PostMessage(new RecapAudioStateMessage(
                    Started: !checkMode,
                    Muted: model.RecapAudio.Muted,
                    Playing: !checkMode && !model.RecapAudio.Muted));
                break;

            case RecapRequestMotionArtMessage req:
                _ = ResolveMotionArtAsync(req);
                break;

            case RecapShareChunkMessage chunk:
                _ = SaveChunkAsync(chunk);
                break;
            case RecapSharePngMessage png:
                _ = HandleSharePngAsync(png);
                break;

            case RecapSeenMessage seen:
                _ = model.MarkRecapSeenAsync(seen.PeriodId);
                break;

            case RecapCloseMessage:
                // Defer closing so webView.Close() never executes re-entrantly inside WebMessageReceived.
                dispatcher.TryEnqueue(() =>
                {
                    if (!disposed) onClose();
                });
                break;

            case RecapErrorMessage err:
                SessionLog.Write("recap.player", "failed", err.Code, error: new InvalidOperationException(err.Message));
                break;
        }
    }

    private async Task ResolveMotionArtAsync(RecapRequestMotionArtMessage request)
    {
        if (checkMode || !model.Settings.MotionArt || string.IsNullOrWhiteSpace(request.TrackKey))
        {
            PostMessage(new RecapMotionResolvedMessage(request.SlideId, request.TrackKey, null));
            return;
        }

        try
        {
            object? entry = BuildMotionEntry(request.TrackKey);
            if (entry == null)
            {
                PostMessage(new RecapMotionResolvedMessage(request.SlideId, request.TrackKey, null));
                return;
            }

            var result = await model.Api.SendAsync<MotionArtResult>("api/motion/resolve", HttpMethod.Post, new { entry });
            if (disposed) return;

            if (result.Status == "ready" && !string.IsNullOrWhiteSpace(result.Url) && MotionPathPattern().IsMatch(result.Url))
            {
                string mapped = $"{VirtualOrigin}/motion?src={Uri.EscapeDataString(result.Url)}";
                PostMessage(new RecapMotionResolvedMessage(
                    request.SlideId,
                    request.TrackKey,
                    mapped,
                    result.Width > 0 ? result.Width : null,
                    result.Height > 0 ? result.Height : null));
                return;
            }
        }
        catch (Exception error)
        {
            SessionLog.Write("recap.motion", "failed", request.TrackKey, error: error);
        }

        if (!disposed)
            PostMessage(new RecapMotionResolvedMessage(request.SlideId, request.TrackKey, null));
    }

    private object? BuildMotionEntry(string trackKey)
    {
        if (trackKey.StartsWith("youtube:", StringComparison.Ordinal))
        {
            var match = summary.Top.Tracks.Concat(summary.Discoveries.TopNew).Concat(summary.DecemberDiscoveries?.TopNew ?? [])
                .FirstOrDefault(t => t.Key == trackKey);
            if (match == null || string.IsNullOrWhiteSpace(match.Artist) || string.IsNullOrWhiteSpace(match.Album))
                return null;
            return new { source = "youtube", song = new { artists = new[] { match.Artist }, album = match.Album } };
        }
        if (Guid.TryParse(trackKey, out _))
            return new { source = "local", trackId = trackKey };
        return null;
    }

    private async Task SaveChunkAsync(RecapShareChunkMessage part)
    {
        try
        {
            if (!Regex.IsMatch(part.Filename, @"^Openfy-[a-zA-Z0-9-]{1,80}\.(mp4|gif|png)$"))
                throw new InvalidDataException();
            var bytes = Convert.FromBase64String(part.Base64);
            if (part.Offset == 0)
            {
                export?.Dispose();
                exportName = part.Filename;
                export = new FileStream(Path.GetTempFileName(), FileMode.Truncate, FileAccess.ReadWrite, FileShare.None,
                    65536, FileOptions.DeleteOnClose | FileOptions.Asynchronous);
            }
            if (export == null || exportName != part.Filename || export.Position != part.Offset ||
                export.Position + bytes.Length > 192 * 1024 * 1024) throw new InvalidDataException();
            await export.WriteAsync(bytes, lifetime.Token);
            if (part.Last)
            {
                using var source = export;
                export = null;
                source.Position = 0;
                var picker = new FileSavePicker { SuggestedFileName = Path.GetFileNameWithoutExtension(part.Filename) };
                string ext = Path.GetExtension(part.Filename);
                picker.FileTypeChoices.Add(ext[1..].ToUpperInvariant(), [ext]);
                WinRT.Interop.InitializeWithWindow.Initialize(picker, WindowsIntegration.Handle(window));
                var file = await picker.PickSaveFileAsync();
                if (file == null || disposed) throw new OperationCanceledException();
                await using var output = await file.OpenStreamForWriteAsync();
                output.SetLength(0);
                await source.CopyToAsync(output, lifetime.Token);
            }
            PostMessage(new RecapShareResultMessage(part.RequestId, Ok: true));
        }
        catch (Exception)
        {
            export?.Dispose();
            export = null;
            if (!disposed) PostMessage(new RecapShareResultMessage(part.RequestId, Ok: false, Error: I18n.T("recap.states.shareError")));
        }
    }

    private async Task HandleSharePngAsync(RecapSharePngMessage message)
    {
        try
        {
            byte[] bytes = Convert.FromBase64String(message.Base64);
            string baseName = Path.GetFileNameWithoutExtension(message.Filename);
            foreach (char invalid in Path.GetInvalidFileNameChars())
                baseName = baseName.Replace(invalid, '-');
            if (string.IsNullOrWhiteSpace(baseName))
                baseName = "openfy-resumen";

            var picker = new FileSavePicker
            {
                SuggestedStartLocation = PickerLocationId.PicturesLibrary,
                SuggestedFileName = baseName,
            };
            picker.FileTypeChoices.Add("Imagen PNG", [".png"]);
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WindowsIntegration.Handle(window));

            var file = await picker.PickSaveFileAsync();
            if (disposed) return;
            if (file != null)
            {
                await FileIO.WriteBytesAsync(file, bytes);
                showNotice(I18n.T("recap.actions.share"));
            }
            PostMessage(new RecapShareResultMessage(message.RequestId, Ok: true));
        }
        catch (Exception error)
        {
            SessionLog.Write("recap.share", "failed", message.SlideId, error: error);
            if (!disposed)
            {
                string errText = I18n.T("recap.states.shareError");
                showNotice(errText);
                PostMessage(new RecapShareResultMessage(message.RequestId, Ok: false, Error: errText));
            }
        }
    }

    private async void OnWebResourceRequested(CoreWebView2 sender, CoreWebView2WebResourceRequestedEventArgs args)
    {
        var deferral = args.GetDeferral();
        try
        {
            if (disposed || core == null) return;
            if (!Uri.TryCreate(args.Request.Uri, UriKind.Absolute, out var uri))
            {
                args.Response = core.Environment.CreateWebResourceResponse(null, 400, "Bad Request", "Content-Type: text/plain");
                return;
            }

            if (uri.AbsolutePath == "/audio" && uri.Host == VirtualHost)
            {
                var query = ParseQuery(uri.Query);
                if (!query.TryGetValue("key", out var key) ||
                    !(summary.Top.Tracks.Concat(summary.Discoveries.TopNew).Concat(summary.DecemberDiscoveries?.TopNew ?? []).Any(t => t.Key == key) ||
                      summary.Soundtrack?.Any(t => t.Key == key) == true ||
                      summary.Top.Artists.Concat(summary.Top.Albums).Any(t => t.TrackKey == key)) ||
                    !int.TryParse(query.GetValueOrDefault("cue"), out int cue) || cue is < 0 or > 950 ||
                    !int.TryParse(query.GetValueOrDefault("ms"), out int ms) || ms is < 1 or > 12000)
                    throw new InvalidDataException();
                var data = await Task.Run(() => model.RecapAudio.ExportClipAsync(key, cue, ms, lifetime.Token));
                var stream = await ToRandomAccessStreamAsync(data);
                if (!disposed && core != null)
                    args.Response = core.Environment.CreateWebResourceResponse(stream, 200, "OK", "Content-Type: audio/wav\r\nCache-Control: no-store");
                return;
            }

            if (string.Equals(uri.AbsolutePath, "/artwork", StringComparison.OrdinalIgnoreCase))
            {
                await ServeArtworkAsync(args, uri);
                return;
            }

            if (string.Equals(uri.AbsolutePath, "/motion", StringComparison.OrdinalIgnoreCase))
            {
                await ServeMotionAsync(args, uri);
                return;
            }

            await ServeStaticAssetAsync(args, uri);
        }
        catch (Exception error)
        {
            SessionLog.Write("recap.resource", "failed", args.Request.Uri.Split('?')[0], error: error);
            if (!disposed && core != null)
            {
                try { args.Response = core.Environment.CreateWebResourceResponse(null, 404, "Not Found", "Content-Type: text/plain"); }
                catch { }
            }
        }
        finally
        {
            deferral.Complete();
        }
    }

    private async Task ServeStaticAssetAsync(CoreWebView2WebResourceRequestedEventArgs args, Uri uri)
    {
        if (!string.Equals(uri.Scheme, "https", StringComparison.OrdinalIgnoreCase)
            || !string.Equals(uri.Host, VirtualHost, StringComparison.OrdinalIgnoreCase))
        {
            args.Response = core!.Environment.CreateWebResourceResponse(null, 403, "Forbidden", "Content-Type: text/plain");
            return;
        }

        string relative = Uri.UnescapeDataString(uri.AbsolutePath).TrimStart('/');
        if (relative.Length == 0)
            relative = "index.html";

        string fullRoot = playerDir.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar;
        string candidate = Path.GetFullPath(Path.Combine(playerDir, relative.Replace('/', Path.DirectorySeparatorChar)));
        if (!candidate.StartsWith(fullRoot, StringComparison.OrdinalIgnoreCase) || !File.Exists(candidate))
        {
            SessionLog.Write("recap.resource", "failed", "static-not-found:" + relative);
            args.Response = core!.Environment.CreateWebResourceResponse(null, 404, "Not Found", "Content-Type: text/plain");
            return;
        }

        byte[] bytes = await File.ReadAllBytesAsync(candidate);
        if (disposed || core == null) return;
        string mime = StaticMimeType(candidate);
        var stream = await ToRandomAccessStreamAsync(bytes);
        if (disposed || core == null) return;
        args.Response = core.Environment.CreateWebResourceResponse(
            stream,
            200,
            "OK",
            $"Content-Type: {mime}\r\nCache-Control: no-cache");
    }

    private async Task ServeArtworkAsync(CoreWebView2WebResourceRequestedEventArgs args, Uri uri)
    {
        var query = ParseQuery(uri.Query);
        if (!query.TryGetValue("src", out string? rawSrc) || string.IsNullOrWhiteSpace(rawSrc))
        {
            SessionLog.Write("recap.resource", "failed", "artwork-missing-src");
            args.Response = core!.Environment.CreateWebResourceResponse(null, 404, "Not Found", "Content-Type: text/plain");
            return;
        }

        int size = 512;
        if (query.TryGetValue("size", out string? sizeRaw) && int.TryParse(sizeRaw, NumberStyles.Integer, CultureInfo.InvariantCulture, out int parsed))
            size = ClampArtworkSize(parsed);

        var result = await model.Artwork.GetAsync(rawSrc, size);
        if (disposed || core == null) return;
        if (string.IsNullOrWhiteSpace(result.Path) || !File.Exists(result.Path))
        {
            SessionLog.Write("recap.resource", "failed", "artwork-empty-path");
            args.Response = core.Environment.CreateWebResourceResponse(null, 404, "Not Found", "Content-Type: text/plain");
            return;
        }

        byte[] bytes = await File.ReadAllBytesAsync(result.Path);
        if (disposed || core == null) return;
        string mime = DetectImageMime(result.Path, bytes);
        var stream = await ToRandomAccessStreamAsync(bytes);
        if (disposed || core == null) return;
        string headers = $"Content-Type: {mime}\r\nCache-Control: private, max-age=3600\r\nAccess-Control-Allow-Origin: {VirtualOrigin}";
        args.Response = core.Environment.CreateWebResourceResponse(stream, 200, "OK", headers);
        SessionLog.Write("recap.resource", "completed", "artwork", status: 200);
    }

    private async Task ServeMotionAsync(CoreWebView2WebResourceRequestedEventArgs args, Uri uri)
    {
        var query = ParseQuery(uri.Query);
        if (!query.TryGetValue("src", out string? rawSrc) || string.IsNullOrWhiteSpace(rawSrc) || !MotionPathPattern().IsMatch(rawSrc))
        {
            args.Response = core!.Environment.CreateWebResourceResponse(null, 404, "Not Found", "Content-Type: text/plain");
            return;
        }

        string targetUrl = $"http://127.0.0.1:{model.Host.Port}{rawSrc}";
        using var request = new HttpRequestMessage(HttpMethod.Get, targetUrl);
        if (args.Request.Headers.Contains("Range"))
        {
            string range = args.Request.Headers.GetHeader("Range");
            if (!string.IsNullOrWhiteSpace(range))
                request.Headers.TryAddWithoutValidation("Range", range);
        }

        using var response = await model.Api.Http.SendAsync(request, HttpCompletionOption.ResponseContentRead);
        if (disposed || core == null) return;

        if (response.StatusCode is not (HttpStatusCode.OK or HttpStatusCode.PartialContent or HttpStatusCode.RequestedRangeNotSatisfiable))
        {
            args.Response = core.Environment.CreateWebResourceResponse(null, 404, "Not Found", "Content-Type: text/plain");
            return;
        }

        byte[] bytes = await response.Content.ReadAsByteArrayAsync();
        if (disposed || core == null) return;

        var headerLines = new List<string>
        {
            "Content-Type: video/mp4",
            "Accept-Ranges: bytes",
            $"Content-Length: {bytes.Length}",
            $"Access-Control-Allow-Origin: {VirtualOrigin}",
        };
        if (response.Content.Headers.ContentRange is { } cr)
            headerLines.Add($"Content-Range: {cr}");

        var stream = await ToRandomAccessStreamAsync(bytes);
        if (disposed || core == null) return;
        args.Response = core.Environment.CreateWebResourceResponse(
            stream,
            (int)response.StatusCode,
            response.ReasonPhrase ?? "OK",
            string.Join("\r\n", headerLines));
    }

    private static async Task<global::Windows.Storage.Streams.InMemoryRandomAccessStream> ToRandomAccessStreamAsync(byte[] bytes)
    {
        var stream = new global::Windows.Storage.Streams.InMemoryRandomAccessStream();
        using var writer = new global::Windows.Storage.Streams.DataWriter(stream.GetOutputStreamAt(0));
        writer.WriteBytes(bytes);
        await writer.StoreAsync();
        await writer.FlushAsync();
        writer.DetachStream();
        stream.Seek(0);
        return stream;
    }

    private static string StaticMimeType(string path) => Path.GetExtension(path).ToLowerInvariant() switch
    {
        ".html" => "text/html; charset=utf-8",
        ".js" or ".mjs" => "application/javascript; charset=utf-8",
        ".css" => "text/css; charset=utf-8",
        ".ttf" => "font/ttf",
        ".woff2" => "font/woff2",
        ".woff" => "font/woff",
        ".svg" => "image/svg+xml",
        ".png" => "image/png",
        ".webp" => "image/webp",
        ".jpg" or ".jpeg" => "image/jpeg",
        ".json" => "application/json; charset=utf-8",
        ".txt" => "text/plain; charset=utf-8",
        _ => "application/octet-stream",
    };

    private static int ClampArtworkSize(int value)
        => value <= 128 ? 128 : value <= 512 ? 512 : 1024;

    private static string DetectImageMime(string path, byte[] bytes)
    {
        if (bytes.Length >= 12
            && bytes[0] == 'R' && bytes[1] == 'I' && bytes[2] == 'F' && bytes[3] == 'F'
            && bytes[8] == 'W' && bytes[9] == 'E' && bytes[10] == 'B' && bytes[11] == 'P')
            return "image/webp";
        if (bytes.Length >= 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47)
            return "image/png";
        if (bytes.Length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF)
            return "image/jpeg";

        return Path.GetExtension(path).ToLowerInvariant() switch
        {
            ".webp" => "image/webp",
            ".jpg" or ".jpeg" => "image/jpeg",
            _ => "image/png",
        };
    }

    private static Dictionary<string, string> ParseQuery(string query)
    {
        var result = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        string trimmed = query.TrimStart('?');
        if (trimmed.Length == 0) return result;
        foreach (string part in trimmed.Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            int eq = part.IndexOf('=');
            if (eq < 0)
                result[Uri.UnescapeDataString(part)] = "";
            else
                result[Uri.UnescapeDataString(part[..eq])] = Uri.UnescapeDataString(part[(eq + 1)..]);
        }
        return result;
    }
}
