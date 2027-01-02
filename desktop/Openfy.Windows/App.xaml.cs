using Microsoft.UI.Xaml;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;
using Openfy.Windows.Views;
using Openfy.Core;

namespace Openfy.Windows;

public partial class App : Application
{
    private Mutex? instance;
    private MainWindow? main;
    private Microsoft.UI.Windowing.AppWindow? hostAppWindow;
    private StartupWindow? splash;
    private readonly StartupCoordinator startup = new();
    private bool launching;
    private readonly CancellationTokenSource applicationLifetime = new();
    private MainViewModel? model;
    private TrayIcon? tray;
    private MediaControls? media;
    private PlayerWindow? mini, widget, fullscreen;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? timer;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? themeDebounce;
    private readonly global::Windows.UI.ViewManagement.UISettings systemColors = new();
    private Microsoft.UI.Dispatching.DispatcherQueue? appDispatch;
    private bool switchingTheme, themePending;
    private bool exiting;
    private EventWaitHandle? quitEvent;
    private RegisteredWaitHandle? quitRegistration;
    private EventWaitHandle? activationEvent;
    private RegisteredWaitHandle? activationRegistration;
    private string? pendingSocialLink;
    // Started by the "Start with Windows" entry (--background); still reveals the splash and main window like Discord.
    private bool background;
    public App()
    {
        UnhandledException += (_, args) => LogNativeError(args.Exception);
        try {
            // A restart (theme change) waits for the previous instance to finish saving before reading its settings.
            if (RestartedFrom() is int previousId)
                try { using var previous = System.Diagnostics.Process.GetProcessById(previousId); previous.WaitForExit(30000); } catch (ArgumentException) { }
            Views.ThemeStartup.Load(MainViewModel.StateDirectory());
            InitializeComponent();
            RequestedTheme = Views.ThemeStartup.Light ? ApplicationTheme.Light : ApplicationTheme.Dark;
        }
        catch (Exception error) { LogNativeError(error); throw; }
    }
    private static void LogNativeError(Exception error)
    {
        SessionLog.Write("native.unhandled", "failed", error: error);
        try {
            var directory = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Openfy", "logs"); Directory.CreateDirectory(directory);
            File.AppendAllText(Path.Combine(directory, "native-error.log"), DateTimeOffset.Now + " " + error + Environment.NewLine);
        } catch { /* Preserve the original failure if logging is unavailable. */ }
    }
    protected override async void OnLaunched(LaunchActivatedEventArgs args)
    {
        string profile = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(MainViewModel.StateDirectory())))[..12];
        string quitName = "Local\\Openfy.Native.Quit." + Environment.UserName + profile;
        if (Environment.GetCommandLineArgs().Contains("--shutdown"))
        { try { using var previous = EventWaitHandle.OpenExisting(quitName); previous.Set(); } catch (WaitHandleCannotBeOpenedException) { } Exit(); return; }
        activationEvent = new EventWaitHandle(false, EventResetMode.AutoReset, "Local\\Openfy.Native.Activate." + Environment.UserName + profile);
        instance = new Mutex(true, "Local\\Openfy.Native." + Environment.UserName + profile, out bool created);
        // After a restart the previous instance may still be releasing it; wait instead of handing activation to it.
        if (!created && RestartedFrom() != null)
            try { created = instance.WaitOne(30000); } catch (AbandonedMutexException) { created = true; }
        // A late sign-in entry (Windows delays Run entries) must not reopen a window the user already closed.
        pendingSocialLink = SocialActivation.Parse(Environment.GetCommandLineArgs());
        var pipeName = "Openfy.Social." + profile;
        if (!created) {
            if (pendingSocialLink == null || !await SocialActivation.SendAsync(pipeName, pendingSocialLink))
                if (!LaunchAtLogin.StartedAtLogin(Environment.GetCommandLineArgs())) activationEvent.Set();
            activationEvent.Dispose();
            Exit();
            return;
        }
        SessionLog.Begin(Path.Combine(MainViewModel.StateDirectory(), "session-logs"));
        if (Views.ThemeStartup.LoadError is { } themeError) SessionLog.Write("theme.load", "failed", error: themeError);
        Views.ThemeResources.Snapshot(Resources);
        if (Views.ThemeStartup.CustomFont is { } startupFont)
            Views.ThemeResources.ApplyFont(Resources, startupFont);
        // Clásico Dark is exactly App.xaml; Clásico Light and other themes recolour the shared brushes before the first window.
        if (Openfy.Core.ThemePalette.Current != Openfy.Core.ThemePalette.Classic) {
            try { Views.ThemeResources.Apply(Resources, Openfy.Core.ThemePalette.Current); SessionLog.Write("theme.apply", Views.ThemeStartup.Theme + "/" + Views.ThemeStartup.Resolved); }
            catch (Exception error) { SessionLog.Write("theme.apply", "failed", error: error); }
        }
        if (StartupEntry.Available) {
            try { if (StartupEntry.Create().Repair()) SessionLog.Write("startup.entry", "repaired"); }
            catch (Exception error) { SessionLog.Write("startup.entry", "failed", error: error); }
        }
        var dispatch = appDispatch = Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
        _ = SocialActivation.ListenAsync(pipeName, link => dispatch.TryEnqueue(() => {
            if (exiting) return;
            if (main == null || startup.Phase != StartupPhase.Ready) pendingSocialLink = link;
            else { _ = ShowMainAsync(); main.OpenSocialLink(link); }
        }), applicationLifetime.Token);
        systemColors.ColorValuesChanged += SystemColorsChanged;
        activationRegistration = ThreadPool.RegisterWaitForSingleObject(activationEvent, (sender, timedOut) => dispatch.TryEnqueue(() => _ = ShowMainAsync()), null, Timeout.Infinite, false);
        quitEvent = new EventWaitHandle(false, EventResetMode.AutoReset, quitName);
        quitRegistration = ThreadPool.RegisterWaitForSingleObject(quitEvent, (sender, timedOut) => dispatch.TryEnqueue(() => _ = ShutdownAsync()), null, Timeout.Infinite, false);
        background = LaunchAtLogin.StartedAtLogin(Environment.GetCommandLineArgs()) && !CheckRun;
        startup.Changed += () => { if (startup.Phase == StartupPhase.Error && !exiting) { var failed = Splash(); failed.Fail(startup.Error); failed.Activate(); } };
        // Both normal and sign-in launches show the splash: the user should always see that Openfy
        // is starting, like Discord. The splash takes the foreground briefly; the main window
        // follows after the backend is ready.
        Splash().Activate();
        await LaunchMainAsync();
    }
    private async Task AfterFirstShownAsync()
    {
        try { await main!.FirstShownAsync(applicationLifetime.Token); }
        catch (OperationCanceledException) { return; }
        await model!.RunAsync(main.ShowPendingReleaseNotesAsync);
    }
    private void RestorePlayers() { if (model!.Settings.MiniVisible) OpenPlayer("mini"); if (model.Settings.WidgetVisible) OpenPlayer("widget"); }
    private StartupWindow Splash()
    {
        if (splash != null) return splash;
        splash = new(() => _ = LaunchMainAsync(), () => _ = ShutdownAsync());
        if (model != null) splash.SetMotion(model.Settings.Effects);
        return splash;
    }
    private async Task LaunchMainAsync()
    {
        if (launching || exiting || startup.Phase == StartupPhase.Ready) return;
        launching = true;
        try {
        var dispatch = Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
        if (model == null) {
            model = new(action => dispatch.TryEnqueue(() => action()));
            // Touching a music video (search, artist shelf) opens Big Picture in video mode.
            model.VideoPlayerRequested += () => OpenPlayer("fullscreen");
            if (MemoryTrace.Enabled) MemoryTrace.Attach(model, dispatch, () => fullscreen);
        }
        splash?.Loading(false);
        bool verifying = Environment.GetCommandLineArgs().Contains("--verify-update");
        await startup.StartAsync(async cancellation => {
            await model.PrepareStartupSettingsAsync(cancellation);
            I18n.Select(model.Settings.Language);
            splash?.SetMotion(model.Settings.Effects);
            if (verifying) { await model.Host.StartAsync(cancellation); await model.RefreshAsync().WaitAsync(cancellation); }
            else await model.InitializeAsync(cancellation);
        }, cancellation => verifying || Environment.GetCommandLineArgs().Any(arg => arg is "--navigation-check" or "--sections-check") ? Task.CompletedTask : model.PrepareStartupContentAsync(applicationLifetime.Token));
        if (exiting || startup.Phase != StartupPhase.Revealing) return;
        model.Settings.Windows.TryGetValue("main", out var placement);
        var host = new Window();
        hostAppWindow = host.AppWindow;
        main = new(host, hostAppWindow, model, OpenPlayer) { Title = "Openfy · Preparando" };
        // Big Picture's Direct3D shaders compile (or load from disk) off the UI thread before it is first opened.
        Graphics.ShaderCache.Warm();
        await main.RevealStartupAsync(placement, () => { splash?.Finish(); splash = null; }, applicationLifetime.Token);
        startup.Complete();
        if (pendingSocialLink is { } link) { pendingSocialLink = null; main.OpenSocialLink(link); }
        SessionLog.Write("startup.window", "revealed", background ? "sign-in" : null);
        tray = CreateTray(main.Host);
        if (CanTouchShellIcons()) { string stateDir = model.Store.Root; _ = Task.Run(() => Branding.RestoreShellIcons(stateDir)); }
        media = new(main.Host, model);
        model.InitializeDiscord(CheckRun);
        timer = dispatch.CreateTimer(); timer.Interval = TimeSpan.FromMilliseconds(100); timer.Tick += (_, _) => {
            UpdatePlaybackWindows();
            model.Tick();
            // The ordinary transport displays seconds. Only visible synchronized lyrics need a faster UI
            // clock (line changes); Direct3D and the per-word fill read the audible clock every frame.
            timer.Interval = TimeSpan.FromMilliseconds(model.Playing && model.WantsLyrics ? 50 : 1000);
        }; timer.Start();
        model.RenderDiagnostics = () => new[] { mini?.Diagnostics, widget?.Diagnostics, fullscreen?.Diagnostics }.OfType<string>().ToArray();
        await model.RunAsync(async () => {
            if (Environment.GetCommandLineArgs().Contains("--verify-update")) {
                var verifyArgs = Environment.GetCommandLineArgs();
                var report = verifyArgs[Array.IndexOf(verifyArgs, "--startup-check") + 1];
                try {
                    await Task.Delay(300);
                    bool visible = main.Content is FrameworkElement element && element.ActualWidth > 0 && element.ActualHeight > 0;
                    await File.WriteAllTextAsync(report, System.Text.Json.JsonSerializer.Serialize(new { passed = visible && model.Host.Connected }));
                } finally { await model.Host.DisposeAsync(); Exit(); }
                return;
            }
            var arguments = Environment.GetCommandLineArgs();
            if (arguments.Contains("--social-check")) {
                try {
                    bool resume = arguments.Contains("--social-resume") && arguments.Contains("--social-test-port");
                    if (!arguments.Contains("--state-dir") || !arguments.Contains("--data-dir") || model.SocialSigned && !resume)
                        throw new IOException("La prueba de Amigos requiere directorios aislados y una cuenta ficticia.");
                    await model.Store.WriteAsync("social-check", resume ? await main.CheckFriendsResumeAsync() : await main.CheckFriendsAsync());
                } catch (Exception error) { await model.Store.WriteAsync("social-check", new { passed = false, error = error.Message }); }
                finally { await ShutdownAsync(); }
                return;
            }
            if (arguments.Contains("--sections-check")) {
                try {
                    if (!arguments.Contains("--state-dir") || !arguments.Contains("--data-dir")) throw new IOException("La prueba de secciones requiere directorios separados.");
                    await model.Store.WriteAsync("sections-performance", await main.CheckSectionsPerformanceAsync());
                } catch (Exception error) { await model.Store.WriteAsync("sections-performance", new { passed = false, error = error.ToString() }); }
                finally { await ShutdownAsync(); }
                return;
            }
            int discordTest = Array.FindIndex(arguments, arg => arg is "--discord-test" or "--discord-live-test");
            if (discordTest >= 0 && discordTest + 1 < arguments.Length) { await DiscordSmokeAsync(arguments[discordTest + 1], arguments[discordTest] == "--discord-live-test"); return; }
            if (arguments.Contains("--navigation-check")) {
                try {
                    if (!arguments.Contains("--state-dir") || !arguments.Contains("--data-dir")) throw new IOException("La prueba de navegación requiere directorios separados.");
                    await model.Store.WriteAsync("navigation-performance", await main.CheckNavigationPerformanceAsync());
                } catch (Exception error) { await model.Store.WriteAsync("navigation-performance", new { passed = false, error = error.ToString() }); }
                finally { await ShutdownAsync(); }
                return;
            }
            if (arguments.Contains("--downloads-check")) {
                try {
                    if (!arguments.Contains("--state-dir") || !arguments.Contains("--data-dir")) throw new IOException("La prueba de rendimiento requiere directorios de prueba separados.");
                    await model.Store.WriteAsync("downloads-performance", await main.CheckDownloadsPerformanceAsync());
                } catch (Exception error) { await model.Store.WriteAsync("downloads-performance", new { passed = false, error = error.ToString() }); }
                finally { await ShutdownAsync(); }
                return;
            }
            int startupCheck = Array.IndexOf(arguments, "--startup-check");
            if (startupCheck >= 0 && startupCheck + 1 < arguments.Length)
            {
                await Task.Delay(300);
                bool visible = main.StartupRevealed && startup.Phase == StartupPhase.Ready && main.Content is FrameworkElement content && content.ActualWidth > 0 && content.ActualHeight > 0;
                await File.WriteAllTextAsync(arguments[startupCheck + 1], System.Text.Json.JsonSerializer.Serialize(new { passed = visible && model.Host.Connected, windowCreated = visible, startup = startup.Phase.ToString(), splashClosed = splash == null, backend = model.Host.Connected, installedDirectory = AppContext.BaseDirectory }, Contracts.Json));
                await ShutdownAsync(); return;
            }
            if (!arguments.Contains("--benchmark-mode")) RestorePlayers();
            int smoke = Array.IndexOf(arguments, "--smoke-test");
            if (smoke >= 0 && smoke + 1 < arguments.Length) await SmokeAsync(arguments[smoke + 1]);
            int listeningTest = Array.IndexOf(arguments, "--listening-test");
            if (listeningTest >= 0 && listeningTest + 1 < arguments.Length) { await ListeningSmokeAsync(arguments[listeningTest + 1]); return; }
            int benchmark = Array.IndexOf(arguments, "--benchmark-mode");
            if (benchmark >= 0 && benchmark + 1 < arguments.Length) await BenchmarkAsync(arguments[benchmark + 1]);
            int youtube = Array.IndexOf(arguments, "--youtube-test");
            if (youtube >= 0 && youtube + 1 < arguments.Length) await RemoteSmokeAsync(arguments[youtube + 1]);
            int offline = Array.IndexOf(arguments, "--offline-test");
            if (offline >= 0 && offline + 1 < arguments.Length) { await OfflineSmokeAsync(arguments[offline + 1]); return; }
            int players = Array.IndexOf(arguments, "--visual-players");
            if (players >= 0 && players + 1 < arguments.Length) { try { await PlayerVisualAsync(arguments[players + 1]); } finally { await ShutdownAsync(); } return; }
            if (VideoBenchmark) { try { await MeasureVideosAsync(); } finally { await ShutdownAsync(); } return; }
            int videoCheck = Array.IndexOf(arguments, "--video-check");
            if (videoCheck >= 0 && videoCheck + 2 < arguments.Length) { try { await VideoCheckAsync(arguments[videoCheck + 1], arguments[videoCheck + 2]); } finally { await ShutdownAsync(); } return; }
            int recapCheck = Array.IndexOf(arguments, "--recap-check");
            if (recapCheck >= 0 && recapCheck + 1 < arguments.Length)
            {
                try
                {
                    if (!arguments.Contains("--state-dir") || !arguments.Contains("--data-dir"))
                        throw new IOException("La prueba de Tu resumen requiere --state-dir y --data-dir aislados.");
                    await main.RecapCheckAsync(arguments[recapCheck + 1]);
                }
                catch (Exception error)
                {
                    await File.WriteAllTextAsync(
                        Path.Combine(arguments[recapCheck + 1], "recap-check.json"),
                        System.Text.Json.JsonSerializer.Serialize(new { passed = false, error = error.ToString() }, Contracts.Json));
                }
                finally { await ShutdownAsync(); }
                return;
            }
            int visual = Array.IndexOf(arguments, "--visual-check");
            if (visual >= 0 && visual + 1 < arguments.Length)
            {
                try { await main.VisualCheckAsync(arguments[visual + 1]); }
                finally { await ShutdownAsync(); }
            }
        });
        if (!exiting && !CheckRun) _ = AfterFirstShownAsync();
        if (!exiting && !Environment.GetCommandLineArgs().Any(arg => arg is "--workspace" || CheckModes.Contains(arg)) && File.Exists(Path.Combine(AppContext.BaseDirectory, ".openfy-installation"))) {
            model.Updates = new(model, ShutdownAsync);
            main.AttachUpdates(model.Updates);
            await model.Updates.StartAsync();
        }
        } catch (OperationCanceledException) when (exiting) { }
        catch (Exception error) {
            SessionLog.Write("startup.window", "failed", error: error);
            if (!exiting && startup.Phase != StartupPhase.Ready) {
                if (main != null) { main.ReleaseForClose(); main.Exiting = true; main.Close(); main = null; }
                hostAppWindow = null;
                var failed = Splash(); failed.Fail(error); failed.Activate();
            }
        }
        finally { launching = false; }
    }
    /// <summary>Self-exiting checks and benchmarks: no update driver and no "Novedades" dialog in front of them.</summary>
    private static readonly string[] CheckModes = ["--startup-check", "--verify-update", "--smoke-test", "--benchmark-mode", "--visual-check", "--recap-check", "--visual-players", "--listening-test", "--youtube-test", "--offline-test", "--navigation-check", "--downloads-check", "--sections-check", "--social-check", "--discord-test", "--discord-live-test", "--video-check"];
    internal static bool CheckRun => VideoBenchmark || Environment.GetCommandLineArgs().Any(CheckModes.Contains);
    private long? trimAfter, closedPlayersAfter;
    private bool idleReleased;
    private static volatile bool windowsHidden;
    private Task? restorePaint;
    private static bool OnScreen(Window? window) => window is { Visible: true, AppWindow.IsVisible: true }
        && window.AppWindow.Presenter is not Microsoft.UI.Windowing.OverlappedPresenter { State: Microsoft.UI.Windowing.OverlappedPresenterState.Minimized };

    private void UpdatePlaybackWindows()
    {
        if (main == null || model == null || exiting || switchingTheme) return;
        bool primary = OnScreen(main.Host), full = OnScreen(fullscreen), compact = OnScreen(mini) || OnScreen(widget);
        // The transport clock and listening checkpoints keep running. A coincident timer tick
        // must not start the history, cover and lyrics refresh before the retained page renders.
        if (primary && restorePaint != null) return;
        bool wasVisible = model.MainWindowVisible;
        model.SetPlaybackWindows(primary, full, compact);
        if (primary != wasVisible) main.SetPlaybackVisible(primary);
        model.Engine.Analyzer.Enabled = (compact || full) && model.Playing && model.Settings.Effects && WindowsIntegration.AnimationsEnabled;

        // Allow quick restores and window transitions without discarding reusable views.
        windowsHidden = !(primary || full || compact);
        if (!windowsHidden)
        {
            trimAfter = null; idleReleased = false;
            if (!HasClosedPlayer) { closedPlayersAfter = null; return; }
            closedPlayersAfter ??= Environment.TickCount64 + 8000;
            if (Environment.TickCount64 < closedPlayersAfter) return;
            closedPlayersAfter = null;
            ReleaseClosedPlayers();
            _ = ReleaseMemoryAsync(null);
            return;
        }
        closedPlayersAfter = null;
        trimAfter ??= Environment.TickCount64 + 8000;
        if (Environment.TickCount64 < trimAfter) return;
        // Track changes bring some pages back; hand them over again every few minutes while hidden.
        trimAfter = Environment.TickCount64 + 300_000;
        if (!idleReleased)
        {
            idleReleased = true;
            main.ReleaseIdleViews();
            ReleaseClosedPlayers();
            Ui.ClearBitmapCache();
        }
        _ = ReleaseMemoryAsync(model.Host.ProcessId);
    }
    private bool HasClosedPlayer => mini?.AppWindow.IsVisible == false || widget?.AppWindow.IsVisible == false || fullscreen?.AppWindow.IsVisible == false;
    // Minimized windows still belong to the user. Only discard closed players.
    private void ReleaseClosedPlayers()
    {
        if (mini?.AppWindow.IsVisible == false) { mini.Destroy(); mini = null; }
        if (widget?.AppWindow.IsVisible == false) { widget.Destroy(); widget = null; }
        if (fullscreen?.AppWindow.IsVisible == false) { fullscreen.Destroy(); fullscreen = null; }
    }
    /// <summary>
    /// Frees what the released views held. Finalizers hand the XAML objects back to the UI thread, so the native heap
    /// is only worth decommitting afterwards. While every window is hidden Windows also takes back the resident pages
    /// of both processes; the few that playback needs return on demand.
    /// </summary>
    private static Task ReleaseMemoryAsync(int? backend) => Task.Run(async () => {
        GC.Collect(GC.MaxGeneration, GCCollectionMode.Forced, blocking: true, compacting: true);
        GC.WaitForPendingFinalizers();
        await Task.Delay(500);
        GC.Collect(GC.MaxGeneration, GCCollectionMode.Forced, blocking: true, compacting: true);
        ReleaseUnusedHeapPages();
        if (backend == null || !windowsHidden) return;
        try
        {
            using var own = System.Diagnostics.Process.GetCurrentProcess(); using var node = System.Diagnostics.Process.GetProcessById(backend.Value);
            K32EmptyWorkingSet(own.Handle); K32EmptyWorkingSet(node.Handle);
        }
        catch (Exception error) when (error is ArgumentException or InvalidOperationException or System.ComponentModel.Win32Exception) { /* The backend may be restarting. */ }
    });
    [System.Runtime.InteropServices.DllImport("kernel32.dll")] private static extern bool K32EmptyWorkingSet(nint process);

    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    private struct HeapOptimization { public uint Version, Flags; }

    [System.Runtime.InteropServices.DllImport("kernel32.dll")]
    private static extern bool HeapSetInformation(nint heap, int kind, ref HeapOptimization info, nuint length);

    private static void ReleaseUnusedHeapPages()
    {
        // Ask Windows to decommit unused native heap blocks.
        const int HeapOptimizeResources = 3;
        var info = new HeapOptimization { Version = 1 };
        HeapSetInformation(0, HeapOptimizeResources, ref info, (nuint)System.Runtime.InteropServices.Marshal.SizeOf<HeapOptimization>());
    }
    private void OpenPlayer(string kind)
    {
        if (model == null || main == null) return;
        var existing = kind == "mini" ? mini : kind == "widget" ? widget : fullscreen;
        if (existing != null) {
            if (kind == "mini") model.Settings.MiniVisible = true; else if (kind == "widget") model.Settings.WidgetVisible = true;
            existing.ShowView(kind == "fullscreen" ? WindowsIntegration.Placement(main) : null);
            if (kind == "fullscreen") main.AppWindow.Hide();
            return;
        }
        model.Settings.Windows.TryGetValue(kind, out var placement);
        if (kind == "fullscreen") placement = WindowsIntegration.Placement(main);
        var created = new PlayerWindow(model, kind, placement, () => {
            if (kind == "mini") model.Settings.MiniVisible = false;
            else if (kind == "widget") model.Settings.WidgetVisible = false;
            else if (!exiting && main != null) { model.LyricsVisible = main.LyricsOpen; _ = ShowMainAsync(); }
        });
        if (kind == "mini") { mini = created; model.Settings.MiniVisible = true; }
        else if (kind == "widget") { widget = created; model.Settings.WidgetVisible = true; }
        else { fullscreen = created; main.AppWindow.Hide(); }
        created.Activate();
    }
    private TrayIcon CreateTray(Window window) => new(window, command => {
        if (command == 1) _ = ShowMainAsync();
        else if (command == 2) OpenPlayer("mini");
        else if (command == 3) OpenPlayer("widget");
        else if (command == 4) _ = ShutdownAsync();
    }, Branding.IcoPath);

    private static bool CanTouchShellIcons() =>
        !Environment.GetCommandLineArgs().Contains("--workspace")
        && !CheckRun
        && Environment.GetEnvironmentVariable("OPENFY_INSTALL_TEST_ROOT") == null;

    private async Task ShowMainAsync(bool activate = true)
    {
        if (exiting) return;
        if (splash != null || main == null) { var shown = Splash(); shown.AppWindow.Show(); shown.Activate(); return; }
        if (themePending) await ApplyThemeAsync(fromPersonalization: false);
        if (exiting || main == null) return;
        var window = main;
        if (window.AppWindow.IsVisible) {
            if (activate) { window.AppWindow.Show(); window.Activate(); }
            return;
        }
        // Subscribe before Show, and keep only the newest pending restore on rapid hide/show.
        var paint = restorePaint = MainWindow.YieldForPaintAsync(250);
        try {
            window.AppWindow.Show(activate);
            await paint;
        } finally {
            if (ReferenceEquals(restorePaint, paint)) {
                restorePaint = null;
                if (!exiting && main == window && OnScreen(window.Host)) UpdatePlaybackWindows();
            }
        }
    }

    private void SystemColorsChanged(global::Windows.UI.ViewManagement.UISettings sender, object args)
    {
        appDispatch?.TryEnqueue(() => {
            if (exiting || model?.Settings.ThemeMode != Themes.SystemMode) return;
            if (themeDebounce == null && appDispatch != null)
            {
                themeDebounce = appDispatch.CreateTimer();
                themeDebounce.Interval = TimeSpan.FromMilliseconds(300);
                themeDebounce.IsRepeating = false;
                themeDebounce.Tick += (_, _) => _ = ApplyThemeAsync(fromPersonalization: false);
            }
            themeDebounce?.Stop();
            themeDebounce?.Start();
        });
    }

    private Microsoft.UI.Xaml.Controls.Image? dissolveImage;
    private Microsoft.UI.Xaml.Media.Imaging.RenderTargetBitmap? dissolveBitmap;
    private Microsoft.UI.Composition.CompositionScopedBatch? dissolveBatch;
    private global::Windows.Foundation.TypedEventHandler<object, Microsoft.UI.Composition.CompositionBatchCompletedEventArgs>? dissolveCompleted;
    private int dissolveGeneration;

    private void ClearDissolve()
    {
        dissolveGeneration++;
        if (dissolveBatch != null)
        {
            if (dissolveCompleted != null) dissolveBatch.Completed -= dissolveCompleted;
            dissolveCompleted = null;
            dissolveBatch.Dispose();
            dissolveBatch = null;
        }
        if (dissolveImage != null)
        {
            try
            {
                Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(dissolveImage).StopAnimation("Opacity");
            }
            catch { }
            (dissolveImage.Parent as Microsoft.UI.Xaml.Controls.Panel)?.Children.Remove(dissolveImage);
            dissolveImage.Source = null;
            dissolveImage = null;
        }
        dissolveBitmap = null;
    }

    private async Task<Microsoft.UI.Xaml.Media.Imaging.RenderTargetBitmap?> CaptureDissolveAsync(MainWindow old)
    {
        ClearDissolve();
        if (!MotionUi.RichMotion || !old.Visible || old.Content is not FrameworkElement root || root.ActualWidth <= 0 || root.ActualHeight <= 0)
            return null;
        try
        {
            var bitmap = new Microsoft.UI.Xaml.Media.Imaging.RenderTargetBitmap();
            await bitmap.RenderAsync(root);
            return bitmap;
        }
        catch { return null; }
    }

    private Microsoft.UI.Xaml.Controls.Image? AttachDissolve(MainWindow next, Microsoft.UI.Xaml.Media.Imaging.RenderTargetBitmap? bitmap)
    {
        if (bitmap == null || next.Content is not Microsoft.UI.Xaml.Controls.Panel nextRoot) return null;
        var image = new Microsoft.UI.Xaml.Controls.Image
        {
            Source = bitmap,
            Stretch = Microsoft.UI.Xaml.Media.Stretch.Fill,
            IsHitTestVisible = false,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch
        };
        Microsoft.UI.Xaml.Controls.Canvas.SetZIndex(image, 999);
        nextRoot.Children.Add(image);
        dissolveBitmap = bitmap;
        dissolveImage = image;
        return image;
    }

    private void StartDissolve(Microsoft.UI.Xaml.Controls.Image? image)
    {
        if (image == null || exiting) { ClearDissolve(); return; }
        int own = ++dissolveGeneration;
        var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(image);
        var compositor = visual.Compositor;
        using var ease = MotionTokens.EaseExit(compositor);
        using var fade = compositor.CreateScalarKeyFrameAnimation();
        fade.InsertKeyFrame(0f, 1f);
        fade.InsertKeyFrame(1f, 0f, ease);
        fade.Duration = TimeSpan.FromMilliseconds(220);
        var batch = dissolveBatch = compositor.CreateScopedBatch(Microsoft.UI.Composition.CompositionBatchTypes.Animation);
        dissolveCompleted = (_, _) =>
        {
            if (own != dissolveGeneration) return;
            ClearDissolve();
        };
        batch.Completed += dissolveCompleted;
        visual.StartAnimation("Opacity", fade);
        batch.End();
    }

    internal async Task<bool> ApplyThemeAsync(bool fromPersonalization)
    {
        if (exiting || switchingTheme || model == null || main == null || startup.Phase != StartupPhase.Ready) return true;
        if (!ThemeStartup.Changes(model.Settings.Theme, model.Settings.ThemeMode, model.Settings.ThemeColors)) { themePending = false; return true; }
        if (!main.Visible || fullscreen?.Visible == true) { themePending = true; return true; }

        switchingTheme = true;
        themePending = false;
        string prevTheme = ThemeStartup.Theme, prevMode = ThemeStartup.Mode;
        var prevColors = Themes.Colors;
        var prevPalette = ThemePalette.Current;
        var old = main;
        var host = old.Host;
        var appWindow = hostAppWindow ??= host.AppWindow;
        var state = old.Snapshot();
        MainWindow? next = null;
        try
        {
            var snapshot = await CaptureDissolveAsync(old);
            ThemeStartup.Select(model.Settings.Theme, model.Settings.ThemeMode, model.Settings.ThemeColors);
            ThemeResources.Apply(Resources, ThemePalette.Current);
            old.ReleaseForClose(releaseBackdrop: false);
            next = new MainWindow(host, appWindow, model, OpenPlayer, swap: true) { Title = "Openfy" };
            next.Restore(state);
            main = next;
            var overlay = AttachDissolve(next, snapshot);
            await next.RevealSwapAsync(applicationLifetime.Token);
            StartDissolve(overlay);
            next.RestoreScroll(state, fromPersonalization);
            if (model.Updates != null) next.AttachUpdates(model.Updates);
            mini?.UpdateTheme(); widget?.UpdateTheme(); fullscreen?.UpdateTheme();
            SessionLog.Write("theme.switch", ThemeStartup.Theme + "/" + ThemeStartup.Resolved);
            return true;
        }
        catch (OperationCanceledException) when (exiting) { ClearDissolve(); return false; }
        catch (Exception error)
        {
            ClearDissolve();
            SessionLog.Write("theme.switch", "failed", error: error);
            ThemeStartup.Select(prevTheme, prevMode, prevColors);
            ThemeResources.Apply(Resources, prevPalette);
            if (next != null) { try { next.ReleaseForClose(releaseBackdrop: false); } catch { } }
            try
            {
                var fallback = new MainWindow(host, appWindow, model, OpenPlayer, swap: true) { Title = "Openfy" };
                fallback.Restore(state);
                main = fallback;
                if (model.Updates != null) fallback.AttachUpdates(model.Updates);
            }
            catch { main = old; }
            return false;
        }
        finally { switchingTheme = false; }
    }

    internal async Task<bool> ApplyFontAsync(bool fromPersonalization)
    {
        if (exiting || switchingTheme || model == null || main == null || startup.Phase != StartupPhase.Ready) return true;
        if (!ThemeStartup.FontChanges(model.Settings.Font, model.Store.Root)) return true;
        string prevFontChoice = ThemeStartup.FontChoice;
        var prevCustomFont = ThemeStartup.CustomFont;
        switchingTheme = true;
        var old = main;
        var host = old.Host;
        var appWindow = hostAppWindow ??= host.AppWindow;
        var state = old.Snapshot();
        MainWindow? next = null;
        try
        {
            var snapshot = await CaptureDissolveAsync(old);
            ThemeStartup.SelectFont(model.Settings.Font, model.Store.Root);
            ThemeResources.ApplyFont(Resources, ThemeStartup.CustomFont);
            if (mini is { Visible: false }) { mini.Destroy(); mini = null; }
            if (widget is { Visible: false }) { widget.Destroy(); widget = null; }
            if (fullscreen is { Visible: false }) { fullscreen.Destroy(); fullscreen = null; }
            old.ReleaseForClose(releaseBackdrop: false);
            next = new MainWindow(host, appWindow, model, OpenPlayer, swap: true) { Title = "Openfy" };
            next.Restore(state);
            main = next;
            var overlay = AttachDissolve(next, snapshot);
            await next.RevealSwapAsync(applicationLifetime.Token);
            StartDissolve(overlay);
            next.RestoreScroll(state, fromPersonalization);
            if (model.Updates != null) next.AttachUpdates(model.Updates);
            if (Ui.IsClay)
            {
                mini?.UpdateTitleFont(); widget?.UpdateTitleFont(); fullscreen?.UpdateTitleFont();
            }
            SessionLog.Write("font.switch", ThemeStartup.FontChoice);
            return true;
        }
        catch (OperationCanceledException) when (exiting) { ClearDissolve(); return false; }
        catch (Exception error)
        {
            ClearDissolve();
            SessionLog.Write("font.switch", "failed", error: error);
            ThemeStartup.SelectFont(prevFontChoice, model.Store.Root);
            ThemeResources.ApplyFont(Resources, prevCustomFont);
            if (next != null) { try { next.ReleaseForClose(releaseBackdrop: false); } catch { } }
            try
            {
                var fallback = new MainWindow(host, appWindow, model, OpenPlayer, swap: true) { Title = "Openfy" };
                fallback.Restore(state);
                main = fallback;
                if (model.Updates != null) fallback.AttachUpdates(model.Updates);
            }
            catch { main = old; }
            return false;
        }
        finally { switchingTheme = false; }
    }

    internal async Task<bool> ApplyLanguageAsync(bool fromPersonalization)
    {
        if (exiting || switchingTheme || model == null || main == null || startup.Phase != StartupPhase.Ready) return true;
        string prevLanguage = I18n.Preference;
        switchingTheme = true;
        var old = main;
        var host = old.Host;
        var appWindow = hostAppWindow ??= host.AppWindow;
        var state = old.Snapshot();
        MainWindow? next = null;
        try
        {
            var snapshot = await CaptureDissolveAsync(old);
            I18n.Select(model.Settings.Language);
            old.ReleaseForClose(releaseBackdrop: false);
            next = new MainWindow(host, appWindow, model, OpenPlayer, swap: true) { Title = "Openfy" };
            next.Restore(state);
            main = next;
            var overlay = AttachDissolve(next, snapshot);
            await next.RevealSwapAsync(applicationLifetime.Token);
            StartDissolve(overlay);
            next.RestoreScroll(state, fromPersonalization);
            if (model.Updates != null) next.AttachUpdates(model.Updates);
            SessionLog.Write("language.switch", I18n.Preference + "/" + I18n.CurrentLocale);
            return true;
        }
        catch (OperationCanceledException) when (exiting) { ClearDissolve(); return false; }
        catch (Exception error)
        {
            ClearDissolve();
            SessionLog.Write("language.switch", "failed", error: error);
            I18n.Select(prevLanguage);
            if (next != null) { try { next.ReleaseForClose(releaseBackdrop: false); } catch { } }
            try
            {
                var fallback = new MainWindow(host, appWindow, model, OpenPlayer, swap: true) { Title = "Openfy" };
                fallback.Restore(state);
                main = fallback;
                if (model.Updates != null) fallback.AttachUpdates(model.Updates);
            }
            catch { main = old; }
            return false;
        }
        finally { switchingTheme = false; }
    }

    private static int? RestartedFrom()
    {
        var arguments = Environment.GetCommandLineArgs();
        int at = Array.IndexOf(arguments, "--after-exit");
        return at >= 0 && at + 1 < arguments.Length && int.TryParse(arguments[at + 1], out int id) ? id : null;
    }
    private bool restarting;
    /// <summary>Starts a fresh instance (which waits for this one to exit) and shuts down: used to apply a new theme. False when it could not start.</summary>
    internal async Task<bool> RestartAsync()
    {
        if (exiting || restarting) return true;
        var arguments = Environment.GetCommandLineArgs().Skip(1).ToList();
        int at = arguments.IndexOf("--after-exit"); if (at >= 0) arguments.RemoveRange(at, Math.Min(2, arguments.Count - at));
        // The new window opens on screen even when this instance started hidden at sign-in.
        arguments.RemoveAll(argument => string.Equals(argument, LaunchAtLogin.BackgroundFlag, StringComparison.OrdinalIgnoreCase));
        arguments.AddRange(["--after-exit", Environment.ProcessId.ToString(System.Globalization.CultureInfo.InvariantCulture)]);
        restarting = true;
        try {
            var start = new System.Diagnostics.ProcessStartInfo(Environment.ProcessPath!) { UseShellExecute = false, WorkingDirectory = Environment.CurrentDirectory };
            foreach (string argument in arguments) start.ArgumentList.Add(argument);
            System.Diagnostics.Process.Start(start);
            SessionLog.Write("app.restart", "started");
        } catch (Exception error) { restarting = false; SessionLog.Write("app.restart", "failed", error: error); return false; }
        await ShutdownAsync();
        return true;
    }
    private async Task ShutdownAsync()
    {
        if (exiting) return; exiting = true; MemoryTrace.Stop(); ClearDissolve(); applicationLifetime.Cancel(); startup.Cancel(); timer?.Stop(); themeDebounce?.Stop();
        systemColors.ColorValuesChanged -= SystemColorsChanged;
        model?.Updates?.Dispose();
        splash?.Finish(); splash = null;
        if (model != null) await model.DisposeAsync();
        media?.Dispose(); tray?.Dispose(); mini?.Destroy(); widget?.Destroy(); fullscreen?.Destroy();
        if (main != null) { main.ReleaseForClose(); main.Exiting = true; main.Close(); }
        hostAppWindow = null;
        activationRegistration?.Unregister(null); activationEvent?.Dispose();
        quitRegistration?.Unregister(null); quitEvent?.Dispose(); startup.Dispose(); instance?.ReleaseMutex(); instance?.Dispose(); Exit();
    }
    /// <summary>
    /// Opt-in QA for the Big Picture video stage: <c>--video-check &lt;dir&gt; &lt;clip.mp4&gt; [--video-audio &lt;audio&gt;]</c>.
    /// The clip is a local AVC file (never the server's video endpoints); with <c>--video-audio</c> (the same clip's audio,
    /// imported into the isolated library and played muted) the stage reports the measured drift against the audible position.
    /// </summary>
    private async Task VideoCheckAsync(string directory, string clip)
    {
        directory = Path.GetFullPath(directory); Directory.CreateDirectory(directory);
        var arguments = Environment.GetCommandLineArgs();
        try
        {
            bool isLoopbackUrl = clip.StartsWith("http://127.0.0.1:", StringComparison.OrdinalIgnoreCase);
            Uri source;
            if (isLoopbackUrl) {
                if (!Uri.TryCreate(clip, UriKind.Absolute, out var parsed) || parsed is null) throw new ArgumentException("La URL local de --video-check no es válida.");
                source = parsed;
            } else {
                if (!File.Exists(clip)) throw new FileNotFoundException("Falta el MP4 de prueba de --video-check.");
                source = new Uri(Path.GetFullPath(clip));
            }
            int audio = Array.IndexOf(arguments, "--video-audio");
            if (audio >= 0 && audio + 1 < arguments.Length) {
                await model!.Host.CallAsync<System.Text.Json.JsonElement>("importPaths", new { paths = new[] { Path.GetFullPath(arguments[audio + 1]) } });
                for (int i = 0; i < 100; i++) { await model.RefreshAsync(); if (model.Library.Tracks.Count > 0) break; await Task.Delay(100); }
                if (model.Library.Tracks.Count == 0) throw new InvalidOperationException("No se importó el audio de --video-audio.");
                model.Volume = 0;
                await model.PlayAsync(model.Describe(new("local", model.Library.Tracks[0].Id)));
            }
            model!.Settings.Effects = true;
            OpenPlayer("fullscreen");
            await fullscreen!.VerifyVideoAsync(directory, source);
        }
        catch (Exception error)
        {
            SessionLog.Write("video.check", "failed", error: error);
            await File.WriteAllTextAsync(Path.Combine(directory, "video-check.json"), System.Text.Json.JsonSerializer.Serialize(new { passed = false, error = error.Message }, Contracts.Json));
        }
    }
    /// <summary>Opt-in QA for fullscreen (cover, split, stacked), mini and widget, background included.</summary>
    private async Task PlayerVisualAsync(string directory)
    {
        directory = Path.GetFullPath(directory); Directory.CreateDirectory(directory);
        var arguments = Environment.GetCommandLineArgs();
        var steps = new Dictionary<string, object>();
        void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
        try
        {
            int fixtures = Array.IndexOf(arguments, "--visual-fixtures");
            Require(fixtures >= 0 && fixtures + 1 < arguments.Length, "Falta --visual-fixtures con canciones de prueba.");
            string[] files = Directory.GetFiles(Path.GetFullPath(arguments[fixtures + 1])).Where(file => file.EndsWith(".mp3") || file.EndsWith(".m4a")).OrderBy(file => file).ToArray();
            await model!.Host.CallAsync<System.Text.Json.JsonElement>("importPaths", new { paths = files });
            for (int i = 0; i < 150; i++) { await model.RefreshAsync(); if (model.Library.Tracks.Count >= files.Length) break; await Task.Delay(100); }
            Require(model.Library.Tracks.Count >= files.Length && files.Length > 0, "No se importaron las canciones de prueba.");
            model.Settings.Effects = true; model.Settings.Force24 = false; model.Settings.CompactLyrics = true; model.Volume = 0;
            if (arguments.Contains("--motion-check")) {
                OpenPlayer("fullscreen");
                steps["motionArt"] = await fullscreen!.VerifyMotionAsync(directory);
                await File.WriteAllTextAsync(Path.Combine(directory, "visual-players.json"), System.Text.Json.JsonSerializer.Serialize(new { passed = true, steps }, Contracts.Json));
                return;
            }
            if (arguments.Contains("--scenes-check")) {
                OpenPlayer("fullscreen");
                steps["scenes"] = await fullscreen!.VerifyScenesAsync(directory, main!);
                await File.WriteAllTextAsync(Path.Combine(directory, "visual-players.json"), System.Text.Json.JsonSerializer.Serialize(new { passed = true, steps }, Contracts.Json));
                return;
            }
            if (arguments.Contains("--big-picture-check") || arguments.Contains("--big-picture-automix")) {
                OpenPlayer("fullscreen");
                if (arguments.Contains("--big-picture-check")) steps["bigPicture"] = await fullscreen!.VerifyBigPictureAsync(directory);
                // The two-cover AutoMix/Crossfade scene; the window may have been reopened by the previous check.
                if (arguments.Contains("--big-picture-automix")) {
                    int layout = Array.IndexOf(arguments, "--visual-mix-layout");
                    string key = layout < 0 ? model.Settings.MixLayout : arguments.ElementAtOrDefault(layout + 1) ?? "";
                    var arrangement = MixScene.ParseArrangement(key);
                    Require(key == MixScene.ArrangementKey(arrangement), "Usa --visual-mix-layout pair|diagonal|stacked.");
                    if (fullscreen == null) OpenPlayer("fullscreen");
                    steps["bigPictureAutomix"] = await fullscreen!.VerifyBigPictureAutomixAsync(directory, arrangement);
                }
                await File.WriteAllTextAsync(Path.Combine(directory, "visual-players.json"), System.Text.Json.JsonSerializer.Serialize(new { passed = true, steps }, Contracts.Json));
                return;
            }
            if (Ui.IsClay && model.Current == null)
            {
                foreach (string kind in new[] { "fullscreen", "mini", "widget" })
                {
                    OpenPlayer(kind);
                    var player = (kind == "fullscreen" ? fullscreen : kind == "mini" ? mini : widget)!;
                    await Task.Delay(450);
                    player.VerifyClayTitleFont();
                    player.VerifyDisabledClayPebble();
                    steps[kind + "-disabled-pebble"] = await player.CaptureAsync(Path.Combine(directory, kind + "-disabled-pebble.png"));
                    player.Close();
                }
            }
            int seekAt = Array.IndexOf(arguments, "--visual-seek");
            double seconds = seekAt >= 0 && seekAt + 1 < arguments.Length ? double.Parse(arguments[seekAt + 1], System.Globalization.CultureInfo.InvariantCulture) : 1.2;
            foreach (var track in model.Library.Tracks.OrderBy(track => track.Title))
            {
                string name = string.Concat(track.Title.Where(char.IsLetterOrDigit)).ToLowerInvariant();
                await model.PlayAsync(model.Describe(new("local", track.Id)));
                await model.SeekAsync(seconds); await Task.Delay(1500); model.Tick();
                OpenPlayer("fullscreen"); await Task.Delay(1200); model.Tick();
                for (int wait = 0; wait < 100 && model.LyricsPending; wait++) await Task.Delay(100);
                await Task.Delay(Openfy.Core.Immersive.LayoutMilliseconds + 200); fullscreen!.SeekLyricsForCheck();
                // Big Picture keeps the lyrics column only for synced lyrics; otherwise the song stays alone in the centre.
                bool synced = model.Lyrics is { Status: "synced" };
                Require(fullscreen.Layout == (synced ? Openfy.Core.Immersive.Split : Openfy.Core.Immersive.Cover), synced ? "La pantalla completa ancha no usó el diseño dividido." : "Una canción sin letra sincronizada no usó la portada centrada.");
                steps[name + (synced ? "-split" : "-cover")] = await fullscreen.CaptureAsync(Path.Combine(directory, name + (synced ? "-fullscreen-lyrics.png" : "-fullscreen-cover.png")));
                // A portrait window reaches the stacked layout that a 16:9 monitor never shows in fullscreen.
                fullscreen.AppWindow.SetPresenter(Microsoft.UI.Windowing.AppWindowPresenterKind.Overlapped); fullscreen.AppWindow.Resize(new(720, 980)); await Task.Delay(800);
                steps[name + (synced ? "-stacked" : "-cover-narrow")] = await fullscreen.CaptureAsync(Path.Combine(directory, name + (synced ? "-fullscreen-stacked.png" : "-fullscreen-cover-narrow.png")));
                Require(fullscreen.Layout == (synced ? Openfy.Core.Immersive.Stacked : Openfy.Core.Immersive.Cover), synced ? "La ventana estrecha no usó el diseño apilado." : "La ventana estrecha mostró letras sin sincronizar.");
                fullscreen.Close(); OpenPlayer("mini"); OpenPlayer("widget"); await Task.Delay(800); model.Tick();
                steps[name + "-mini"] = await mini!.CaptureAsync(Path.Combine(directory, name + "-mini.png"));
                steps[name + "-widget"] = await widget!.CaptureAsync(Path.Combine(directory, name + "-widget.png"));
                mini.Close(); widget.Close();
            }
            await File.WriteAllTextAsync(Path.Combine(directory, "visual-players.json"), System.Text.Json.JsonSerializer.Serialize(new { passed = true, steps }, Contracts.Json));
        }
        catch (Exception error) { await File.WriteAllTextAsync(Path.Combine(directory, "visual-players.json"), System.Text.Json.JsonSerializer.Serialize(new { passed = false, error = error.ToString(), steps }, Contracts.Json)); }
    }
    private async Task SmokeAsync(string fixture)
    {
        string report = Path.Combine(model!.Store.Root, "native-smoke.json");
        var steps = new Dictionary<string, object>();
        try
        {
            void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
            await AppearanceSmokeAsync(steps);
            model.Settings.Force24 = false; model.Settings.Effects = true;
            await model.Host.CallAsync<System.Text.Json.JsonElement>("importPaths", new { paths = new[] { Path.GetFullPath(fixture) } });
            for (int i = 0; i < 100; i++) { await model.RefreshAsync(); if (model.Library.Tracks.Count > 0) break; await Task.Delay(100); }
            Require(model.Library.Tracks.Count > 0, "La importación del puente local no produjo una canción."); steps["import"] = true;
            model.Volume = 0;
            await model.PlayAsync(model.Describe(new("local", model.Library.Tracks[0].Id)));
            await Task.Delay(700); model.Tick(); Require(model.Position > .1, "El audio nativo no avanzó."); steps["wasapi"] = model.Position;
            await ThemeSwitchSmokeAsync(steps);
            int previousNode = model.Host.ProcessId!.Value;
            double beforeRecovery = model.Engine.Position;
            using (var ownedNode = System.Diagnostics.Process.GetProcessById(previousNode)) ownedNode.Kill();
            for (int i = 0; i < 150; i++) { await Task.Delay(100); if (model.Host.Connected && model.Host.ProcessId != previousNode) break; }
            Require(model.Host.Connected && model.Host.ProcessId != previousNode, "Node no se recuperó tras una caída.");
            Require(model.Playing && model.Engine.Position > beforeRecovery, "La caída de Node interrumpió el archivo local abierto.");
            steps["nodeRecovery"] = true;
            model.Engine.Pause(); await model.SeekAsync(1); Require(!model.Playing, "Seek pausado inició la reproducción."); steps["pausedSeek"] = model.Position;
            await model.LoadLyricsAsync(); steps["lyrics"] = model.Lyrics?.Status ?? "not_found";
            await model.ToggleAsync(); OpenPlayer("mini"); OpenPlayer("widget"); OpenPlayer("fullscreen");
            var monitors = WindowsIntegration.Displays();
            if (monitors.Count > 1) widget!.AppWindow.Move(new(monitors[1].Work.Left + 30, monitors[1].Work.Top + 30));
            steps["monitors"] = monitors.Select(display => new { display.Name, display.Hz }).ToArray();
            await Task.Delay(2500);
            steps["normalRendering"] = model.RenderDiagnostics();
            Require(mini!.ActualFps > 0 && widget!.ActualFps > 0 && fullscreen!.ActualFps > 0, "Una vista no produjo frames Direct3D.");
            steps["windowInteraction"] = new[] { await mini!.VerifyCaptionAsync(), await widget!.VerifyCaptionAsync() };
            model.Settings.Force24 = true; await Task.Delay(2200);
            Require(mini!.TargetFps <= 24 && widget!.TargetFps <= 24 && fullscreen!.TargetFps <= 24, "El límite global de 24 FPS no se aplicó."); steps["limitedRendering"] = model.RenderDiagnostics();
            model.Engine.Pause(); await Task.Delay(1200); Require(mini!.TargetFps == 0 && widget!.TargetFps == 0 && fullscreen!.TargetFps == 0, "Las vistas pausadas siguen renderizando."); steps["pausedRendering"] = true;
            void CloseViews() { mini?.Close(); widget?.Close(); fullscreen?.Close(); }
            var observedWindows = new List<WeakReference<PlayerWindow>>();
            async Task Cycle() { CloseViews(); OpenPlayer("mini"); OpenPlayer("widget"); OpenPlayer("fullscreen"); observedWindows.Add(new(mini!)); observedWindows.Add(new(widget!)); observedWindows.Add(new(fullscreen!)); await Task.Delay(300); CloseViews(); await Task.Delay(100); }
            for (int i = 0; i < 3; i++) await Cycle();
            GC.Collect(); GC.WaitForPendingFinalizers(); GC.Collect(); await Task.Delay(300);
            using var currentProcess = System.Diagnostics.Process.GetCurrentProcess(); currentProcess.Refresh();
            long beforeBytes = currentProcess.PrivateMemorySize64; int beforeHandles = currentProcess.HandleCount, beforeThreads = currentProcess.Threads.Count;
            for (int i = 0; i < 5; i++) await Cycle();
            GC.Collect(); GC.WaitForPendingFinalizers(); GC.Collect(); await Task.Delay(500); currentProcess.Refresh();
            int firstGrowth = currentProcess.HandleCount - beforeHandles;
            beforeBytes = currentProcess.PrivateMemorySize64; beforeHandles = currentProcess.HandleCount; beforeThreads = currentProcess.Threads.Count;
            for (int i = 0; i < 5; i++) await Cycle();
            GC.Collect(); GC.WaitForPendingFinalizers(); GC.Collect(); await Task.Delay(500); currentProcess.Refresh();
            int retained = observedWindows.Select(reference => reference.TryGetTarget(out var window) ? window : null).OfType<PlayerWindow>().Distinct().Count();
            steps["windowCycles"] = new { count = 13, retainedPlayerWindows = retained, firstBatchHandleDelta = firstGrowth, privateDeltaMiB = (currentProcess.PrivateMemorySize64 - beforeBytes) / 1048576d, handleDelta = currentProcess.HandleCount - beforeHandles, threadDelta = currentProcess.Threads.Count - beforeThreads };
            Require(retained == 3, "Las vistas no reutilizan sus tres ventanas.");
            Require(currentProcess.HandleCount - beforeHandles < 8 && currentProcess.Threads.Count - beforeThreads < 8 && currentProcess.PrivateMemorySize64 - beforeBytes < 16 * 1048576, "Los ciclos de ventanas acumulan recursos después del calentamiento.");
            await File.WriteAllTextAsync(report, System.Text.Json.JsonSerializer.Serialize(new { passed = true, steps }, Contracts.Json));
        }
        catch (Exception error) { await File.WriteAllTextAsync(report, System.Text.Json.JsonSerializer.Serialize(new { passed = false, error = error.ToString(), steps }, Contracts.Json)); }
        finally { await ShutdownAsync(); }
    }
    private async Task BenchmarkAsync(string scenario)
    {
        try
        {
            model!.Settings.Force24 = scenario == "limited"; model.Settings.Effects = true;
            model.Volume = 0;
            if (scenario == "tray") { await BenchmarkTrayAsync(); return; }
            if (scenario != "idle" && model.Library.Tracks.Count > 0) await model.PlayAsync(model.Describe(new("local", model.Library.Tracks[0].Id)));
            if (scenario is "animated" or "limited") { OpenPlayer("mini"); OpenPlayer("widget"); OpenPlayer("fullscreen"); }
            if (scenario is "fullscreen" or "mini" or "widget") OpenPlayer(scenario);
            // A realistic session: Big Picture opened and closed, then a walk through the main sections.
            if (scenario == "session")
            {
                await Task.Delay(1000); OpenPlayer("fullscreen"); await Task.Delay(4000); fullscreen!.Close(); await Task.Delay(700);
                foreach (string view in new[] { "library", "favorites", "downloads", "settings", "home" }) { model.ShowLocal(view); await Task.Delay(900); }
            }
            await model.Store.WriteAsync("benchmark-ready", new { scenario, pid = Environment.ProcessId, node = model.Host.ProcessId, rendering = model.RenderDiagnostics() });
            await Task.Delay(TimeSpan.FromMinutes(2));
        }
        finally { await ShutdownAsync(); }
    }
    private async Task RemoteSmokeAsync(string id)
    {
        var steps = new Dictionary<string, object>();
        try
        {
            model!.Volume = 0;
            var result = await model.Api.GetAsync<SongPage>("api/music/search?q=Lady%20Gaga%20Bad%20Romance");
            var song = result.Songs.FirstOrDefault(song => song.VideoId == id) ?? new YouTubeSong(id, "Comprobación de YouTube", [], null, null, null);
            await model.PlayAsync(model.Describe(new("youtube", Song: song)));
            await Task.Delay(3500); model.Tick();
            if (!model.Playing || model.Position < 1 || model.Duration < 10) throw new IOException("El audio remoto no avanzó. " + model.Error);
            steps["initialPosition"] = model.Position; steps["duration"] = model.Duration;
            double target = model.Duration * .55;
            await model.SeekAsync(target); await Task.Delay(2000); model.Tick();
            if (!model.Playing || model.Position < target + .5) throw new IOException("El audio remoto no continuó tras el salto. " + model.Error);
            steps["seekPosition"] = model.Position;
            model.Engine.Pause(); await model.SeekAsync(5);
            if (model.Playing) throw new IOException("El salto pausado inició audio remoto.");
            await model.Store.WriteAsync("youtube-smoke", new { passed = true, id, steps });
        }
        catch (Exception error) { await model!.Store.WriteAsync("youtube-smoke", new { passed = false, id, steps, error = error.ToString() }); }
        finally { await ShutdownAsync(); }
    }
}
