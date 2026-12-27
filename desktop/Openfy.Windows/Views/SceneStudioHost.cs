using System.ComponentModel;
using System.Text.Json;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;
using Openfy.Core;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;

namespace Openfy.Windows.Views;

/// <summary>Ephemeral WinUI host for the same local studio used on the web. No navigation to the Openfy server.</summary>
internal sealed class SceneStudioHost : IDisposable
{
    private readonly MainViewModel model;
    private readonly bool settings;
    private readonly DispatcherQueueTimer? timer;
    private readonly string entry;
    private readonly WebView2 view = new() { DefaultBackgroundColor = Microsoft.UI.Colors.Transparent };
    private CoreWebView2? core;
    private bool disposed, started, ready, idle, expanded, active, lyrics;
    private string? coverKey, coverData;
    private int coverGeneration;
    private (SongRow? Row, LyricsLine[]? Lines, string[] Palette)? sent;
    private SceneStudio.Sample? previous;
    public bool Painted { get; private set; }
    public bool MenuOpen { get; private set; }
    public Grid Root { get; } = new();
    public event Action? Changed, Activity, Escape, Failed;
    internal CoreWebView2? Core => core;

    public SceneStudioHost(MainViewModel model, bool settings)
    {
        this.model = model;
        this.settings = settings;
        entry = SceneStudio.Entry(settings);
        Root.Opacity = 0;
        Root.IsHitTestVisible = false;
        if (settings) Root.Height = 380;
        else
        {
            timer = Root.DispatcherQueue.CreateTimer();
            timer.Interval = TimeSpan.FromSeconds(1d / SceneStudio.ClockHz);
            timer.Tick += Tick;
            model.FullPlayerChanged += VisibilityChanged;
        }
        AutomationProperties.SetName(view, I18n.T("player.chooseScene"));
        AutomationProperties.SetAutomationId(view, settings ? "scenes-studio-settings" : "scenes-studio-stage");
        Root.Children.Add(view);
        Root.Loaded += Loaded;
        model.ArtworkChanged += Track;
        model.ContentChanged += Track;
        model.PropertyChanged += PropertyChanged;
        model.SettingsChanged += Options;
        WindowsIntegration.AnimationsEnabledChanged += MotionChanged;
    }

    private async void Loaded(object sender, RoutedEventArgs args)
    {
        if (disposed || started) return;
        started = true;
        try
        {
            string folder = Path.Combine(AppContext.BaseDirectory, "Assets", "ScenesPlayer");
            if (!File.Exists(Path.Combine(folder, "index.html"))) throw new FileNotFoundException("Falta el estudio de escenas.");
            var environment = await CoreWebView2Environment.CreateWithOptionsAsync(null,
                Path.Combine(MainViewModel.StateDirectory(), "scenes-webview"), null);
            if (disposed) return;
            await view.EnsureCoreWebView2Async(environment);
            if (disposed) return;
            core = view.CoreWebView2;
            core.Settings.AreHostObjectsAllowed = false;
            core.Settings.IsStatusBarEnabled = core.Settings.IsZoomControlEnabled = core.Settings.IsPinchZoomEnabled = false;
            core.Settings.AreDefaultContextMenusEnabled = core.Settings.AreBrowserAcceleratorKeysEnabled = false;
            core.Settings.AreDefaultScriptDialogsEnabled = core.Settings.IsSwipeNavigationEnabled = core.Settings.AreDevToolsEnabled = false;
            core.SetVirtualHostNameToFolderMapping(SceneStudio.Host, folder, CoreWebView2HostResourceAccessKind.Deny);
            core.NavigationStarting += RestrictNavigation;
            core.NewWindowRequested += BlockWindow;
            core.WebMessageReceived += Receive;
            core.ProcessFailed += ProcessFailed;
            core.Navigate(entry);
            await Task.Delay(15000);
            if (!disposed && !Painted) Fail(new TimeoutException(ready ? "No se presentó el estudio de escenas." : "No se inició el estudio de escenas."));
        }
        catch (Exception error) { if (!disposed) Fail(error); }
    }

    private void RestrictNavigation(CoreWebView2 sender, CoreWebView2NavigationStartingEventArgs args)
        => args.Cancel = args.Uri != entry || ready;

    private static void BlockWindow(CoreWebView2 sender, CoreWebView2NewWindowRequestedEventArgs args) => args.Handled = true;

    private void ProcessFailed(CoreWebView2 sender, CoreWebView2ProcessFailedEventArgs args)
    {
        if (args.ProcessFailedKind is CoreWebView2ProcessFailedKind.BrowserProcessExited or CoreWebView2ProcessFailedKind.RenderProcessExited)
            Fail(new InvalidOperationException(args.ProcessFailedKind.ToString()));
    }

    private void Fail(Exception error)
    {
        if (disposed) return;
        SessionLog.Write("scenes.studio", "failed", settings ? "settings" : "stage", error: error);
        ready = false;
        timer?.Stop();
        Root.DispatcherQueue.TryEnqueue(() => { if (!disposed) Failed?.Invoke(); });
    }

    private void Receive(CoreWebView2 sender, CoreWebView2WebMessageReceivedEventArgs args)
    {
        if (disposed) return;
        var command = SceneStudio.ReadCommand(args.Source, settings, args.WebMessageAsJson, model.Current?.Key, model.Duration);
        switch (command?.Type)
        {
            case "ready" when !ready:
                ready = true;
                Options();
                Track();
                Clock();
                break;
            case "painted" when ready && !Painted:
                Painted = true;
                Root.Opacity = 1;
                Root.IsHitTestVisible = true;
                Changed?.Invoke();
                break;
            case "failed": Fail(new InvalidOperationException("No se pudo dibujar el estudio.")); break;
            case "size": Root.Height = Math.Ceiling(command.Height); break;
            case "activity": Activity?.Invoke(); break;
            case "menu": MenuOpen = command.Open; Activity?.Invoke(); Changed?.Invoke(); break;
            case "escape": Escape?.Invoke(); break;
            case "toggle": _ = model.RunAsync(model.ToggleAsync); break;
            case "favorite" when model.Current is { } current: _ = model.RunAsync(() => model.FavoriteAsync(current)); break;
            case "seek": _ = model.RunAsync(() => model.SeekAsync(command.Seconds)); break;
        }
    }

    private void Post<T>(T message)
    {
        if (!ready || disposed || core == null) return;
        try { core.PostWebMessageAsJson(JsonSerializer.Serialize(message, Contracts.Json)); }
        catch (Exception error) { Fail(error); }
    }

    public void SetStage(bool visible, bool showLyrics, bool isIdle)
    {
        if (settings || disposed) return;
        if (idle != isIdle) { idle = isIdle; Options(); }
        if (lyrics != showLyrics) { lyrics = showLyrics; Track(); }
        active = visible;
        Clock();
    }

    public void SetExpanded(bool value)
    {
        if (expanded == value) return;
        expanded = value;
        Options();
    }

    public void Dismiss() => Post(new { type = "dismiss" });
    private void MotionChanged() => Root.DispatcherQueue.TryEnqueue(Options);
    private void Options() => Post(new
    {
        type = "options", locale = I18n.CurrentLocale, idle, expanded,
        effects = model.Settings.Effects && WindowsIntegration.AnimationsEnabled,
        motion = model.Settings.MotionUi, transparency = model.Settings.Transparency,
        force24 = model.Settings.Force24,
        theme = new { Ui.P.Text, Ui.P.TextMuted, Ui.P.TextStrong, Ui.P.Bg, surface = Ui.IsMinimal ? Ui.P.Bg : Ui.P.Surface, Ui.P.Overlay, Ui.P.Accent },
    });

    private void PropertyChanged(object? sender, PropertyChangedEventArgs args)
    {
        if (args.PropertyName is nameof(model.Current)) Track();
        if (args.PropertyName is nameof(model.Playing) or nameof(model.Buffering) or nameof(model.Duration)
            || args.PropertyName == nameof(model.Position) && timer?.IsRunning != true) Clock();
    }

    private void VisibilityChanged(bool visible) => Clock();
    private void Tick(DispatcherQueueTimer sender, object args) => Clock();
    private void Clock()
    {
        if (disposed || !ready || timer == null) return;
        bool visible = active && model.FullPlayerVisible;
        if (!visible && previous?.Playing == false) return;
        bool playing = visible && model.Playing && !model.Buffering;
        if (playing && !timer.IsRunning) timer.Start();
        else if (!playing && timer.IsRunning) timer.Stop();
        double position = model.LivePosition;
        var frame = playing && model.Settings.Effects ? model.Engine.Analyzer.At(position) : null;
        var sample = SceneStudio.Clock(position, model.Duration, playing, frame);
        if (previous == sample) return;
        previous = sample;
        Post(sample);
    }

    public void Track()
    {
        if (!ready || disposed) return;
        var row = model.Current;
        var lines = !settings && lyrics && model.Lyrics is { Status: "synced" } result && result.Key == row?.Key ? result.Lines : null;
        var key = (row?.Key ?? "") + "|" + model.Cover;
        bool newCover = coverKey != key;
        if (!newCover && sent == (row, lines, model.Palette)) return;
        sent = (row, lines, model.Palette);
        if (newCover) { coverData = null; coverKey = key; }
        Post(new { type = "track", track = new
        {
            id = row?.Key ?? "", title = row?.Title ?? "", artist = row?.Artist ?? "",
            favorite = row?.Favorite ?? false, artwork = coverData, palette = model.Palette, lines,
        } });
        if (newCover && row?.Artwork != null && !string.IsNullOrEmpty(model.Cover))
            _ = SendCoverAsync(row, ++coverGeneration);
    }

    private async Task SendCoverAsync(SongRow row, int generation)
    {
        try
        {
            var result = await model.Artwork.GetAsync(row.Artwork!, 128);
            if (disposed || generation != coverGeneration || result.Path is not { Length: > 0 } path ||
                !File.Exists(path) || new FileInfo(path).Length > 1024 * 1024) return;
            var bytes = await File.ReadAllBytesAsync(path);
            if (disposed || generation != coverGeneration || row.Key != model.Current?.Key || bytes.Length < 12) return;
            string mime = bytes[0] == 0x89 ? "image/png" : bytes[0] == 'R' ? "image/webp" : "image/jpeg";
            coverData = $"data:{mime};base64," + Convert.ToBase64String(bytes);
            Post(new { type = "cover", id = row.Key, artwork = coverData });
        }
        catch (Exception) { /* The supplied palette remains available offline. */ }
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        if (timer != null)
        {
            timer.Stop();
            timer.Tick -= Tick;
            model.FullPlayerChanged -= VisibilityChanged;
        }
        model.ArtworkChanged -= Track;
        model.ContentChanged -= Track;
        model.PropertyChanged -= PropertyChanged;
        model.SettingsChanged -= Options;
        WindowsIntegration.AnimationsEnabledChanged -= MotionChanged;
        Root.Loaded -= Loaded;
        if (core != null)
        {
            core.NavigationStarting -= RestrictNavigation;
            core.NewWindowRequested -= BlockWindow;
            core.WebMessageReceived -= Receive;
            core.ProcessFailed -= ProcessFailed;
            core = null;
        }
        view.Close();
        Root.Children.Clear();
    }
}
