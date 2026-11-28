using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Views;

namespace Openfy.Windows;

public partial class App
{
    // Runs only inside the existing opt-in smoke, using its isolated data and state.
    private async Task AppearanceSmokeAsync(Dictionary<string, object> steps)
    {
        void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
        static string Style(DependencyObject node)
        {
            var values = new List<string>();
            void Walk(DependencyObject item) {
                if (item is TextBlock text) values.Add($"text:{text.FontSize}");
                if (item is Border border) values.Add($"border:{border.CornerRadius}:{border.Background switch { AcrylicBrush glass => $"{glass.TintColor}:{glass.TintOpacity}", SolidColorBrush solid => solid.Color.ToString(), _ => "other" }}");
                if (item is Button button) values.Add($"button:{button.CornerRadius}");
                if (item is Grid grid) values.Add($"grid:{grid.Padding}");
                for (int i = 0; i < VisualTreeHelper.GetChildrenCount(item); i++) Walk(VisualTreeHelper.GetChild(item, i));
            }
            Walk(node); return string.Join(";", values);
        }
        var root = (FrameworkElement)main!.Content!;
        Appearance.Apply(root);
        string first = Style(root);
        Appearance.Apply(root); Appearance.Apply(root);
        Require(first == Style(root), "La aplicación repetida de apariencia alteró sus medidas.");
        var display = new TextBlock { FontSize = 80, Tag = "display" };
        Appearance.Apply(display); Require(display.FontSize == 80, "El título de artista perdió su escala.");
        var artwork = new Border { CornerRadius = new(24), Tag = "home-artwork" };
        Appearance.Apply(artwork); Require(artwork.CornerRadius.TopLeft == 24, "La portada perdió su geometría.");
        steps["appearanceIdempotent"] = true;

        var song = new YouTubeSong("abcdefghijk", "Actual", ["Openfy"], null, null, 120);
        var selected = song with { VideoId = "12345678901", Title = "Seleccionada" };
        var playback = new PlaybackSnapshot(3, [new("youtube", Song: song, QueueId: "appearance-0"), new("youtube", Song: selected, QueueId: "appearance-1"), new("youtube", Song: song, QueueId: "appearance-2")], 1, 27.25, "all", true, .42, ["appearance-2", "appearance-1", "appearance-0"]);
        var arguments = Environment.GetCommandLineArgs();
        int external = Array.IndexOf(arguments, "--appearance-session");
        string sessionPath = Path.Combine(model!.Store.Root, "appearance-import.json");
        foreach (bool? previous in new bool?[] { null, false, true }) {
            var preferences = new JsonObject { ["effects"] = false };
            if (previous.HasValue) preferences["newDesign"] = previous.Value;
            await File.WriteAllTextAsync(sessionPath, new JsonObject { ["version"] = 1, ["preferences"] = preferences, ["playback"] = JsonSerializer.SerializeToNode(playback, Contracts.Json) }.ToJsonString());
            await model.ImportSessionAsync(sessionPath);
            Require(!model.Playing && model.CurrentIndex == 1 && model.Position == 27.25 && model.Volume == .42 && model.ShuffleEnabled && model.RepeatMode == "all" && !model.Settings.Effects, "La importación antigua cambió la reproducción o los efectos.");
            Require(model.Queue.Select(row => row.Entry.QueueId).SequenceEqual(playback.Queue.Select(entry => entry.QueueId)), "Se perdieron apariciones de la cola.");
        }
        if (external >= 0 && external + 1 < arguments.Length) await model.ImportSessionAsync(arguments[external + 1]);
        string exportPath = Path.Combine(model.Store.Root, "appearance-export.json");
        await model.ExportSessionAsync(exportPath);
        var exported = JsonNode.Parse(await File.ReadAllTextAsync(exportPath))!;
        Require(JsonNode.DeepEquals(exported["playback"], JsonSerializer.SerializeToNode(playback, Contracts.Json)), "La sesión intercambiada cambió la cola o el orden original.");
        var exportedPreferences = exported["preferences"]!.AsObject();
        Require(exportedPreferences.Count == 3 && !exportedPreferences.ContainsKey("newDesign")
            && exportedPreferences["effects"]!.GetValue<bool>() == false
            && exportedPreferences["theme"]?.GetValue<string>() == model.Settings.Theme
            && exportedPreferences["themeMode"]?.GetValue<string>() == model.Settings.ThemeMode,
            "La exportación conserva preferencias de diseño retiradas.");
        await model.ImportSessionAsync(exportPath);
        steps["appearanceSessionCompatibility"] = true;
        steps["appearanceWebSessionImported"] = external >= 0;
        // Leave the normal audio/rendering smoke with an empty queue and its own settings.
        await File.WriteAllTextAsync(sessionPath, JsonSerializer.Serialize(PlaybackSnapshot.Empty, Contracts.Json));
        await model.ImportSessionAsync(sessionPath);

        // Branding smoke: logo variant + custom TTF font import/apply/delete.
        string prevLogo = model.Settings.Logo, prevFont = model.Settings.Font;
        model.Settings.Logo = "lilac";
        ApplyLogo();
        Require(ThemeStartup.Logo.IcoPath.EndsWith("Openfy-lilac.ico", StringComparison.OrdinalIgnoreCase), "ApplyLogo no seleccionó Openfy-lilac.ico.");
        model.Settings.Logo = prevLogo;
        ApplyLogo();

        string? sampleFont = new[] {
            Path.Combine(AppContext.BaseDirectory, "fonts", "inter_regular.ttf"),
            Path.Combine(Environment.CurrentDirectory, "android", "app", "src", "main", "res", "font", "inter_regular.ttf"),
            Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "..", "android", "app", "src", "main", "res", "font", "inter_regular.ttf")),
            Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "..", "..", "android", "app", "src", "main", "res", "font", "inter_regular.ttf")),
        }.FirstOrDefault(File.Exists);
        if (sampleFont == null && arguments.Contains("--workspace"))
            throw new InvalidOperationException("No se encontró inter_regular.ttf para validar la fuente importada.");
        if (sampleFont != null)
        {
            var imported = Openfy.Windows.Services.Branding.ImportFont(sampleFont, model.Store.Root);
            model.Settings.Font = BrandingCatalog.CustomFontPrefix + imported.Id;
            Require(await ApplyFontAsync(true), "ApplyFontAsync falló con una fuente TTF importada.");
            Require(ThemeStartup.CustomFont?.Source.StartsWith("ms-appx:///UserFonts/", StringComparison.OrdinalIgnoreCase) == true, "ThemeStartup.CustomFont no apunta a UserFonts.");
            Openfy.Windows.Services.Branding.DeleteCustomFont(imported.Id, model.Store.Root);
            model.Settings.Font = prevFont;
            Require(await ApplyFontAsync(true), "No se pudo restaurar la fuente original.");
            steps["brandingFontSwitch"] = true;
        }
        steps["brandingLogoSwitch"] = true;
    }

    private async Task ThemeSwitchSmokeAsync(Dictionary<string, object> steps)
    {
        void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
        var originalBg = ((SolidColorBrush)Resources["OpenfyBackground"]).Color;
        string initialTheme = ThemeStartup.Theme, initialMode = ThemeStartup.Mode, initialBgHex = ThemePalette.Current.Bg;
        var initialHost = main!.Host;
        double startPosition = model!.Engine.Position;
        var oldWindows = new List<WeakReference<MainWindow>>();
        async Task SwitchTo(string theme, string mode, string expectedHex)
        {
            bool shouldRebuild = ThemeStartup.Changes(theme, mode);
            var previous = main!;
            if (shouldRebuild) oldWindows.Add(new(previous));
            model.Settings.Theme = theme; model.Settings.ThemeMode = mode;
            Require(await ApplyThemeAsync(true), $"El cambio a {theme}/{mode} falló.");
            if (shouldRebuild) Require(!ReferenceEquals(main, previous), "La ventana principal no se reconstruyó.");
            Require(ReferenceEquals(main!.Host, initialHost), "La ventana anfitriona no debe recrearse.");
            Require(Ui.IsClay == (theme == "lilac-clay"), $"Ui.IsClay esperaba {theme == "lilac-clay"} y obtuvo {Ui.IsClay}.");
            Require(Ui.IsMinimal == (theme == "lilac-minimal"), $"Ui.IsMinimal esperaba {theme == "lilac-minimal"} y obtuvo {Ui.IsMinimal}.");
            bool liquid = theme is not ("lilac-clay" or "lilac-minimal");
            Require(Ui.IsLiquid == liquid, $"Ui.IsLiquid esperaba {liquid} y obtuvo {Ui.IsLiquid}.");
            Require(Ui.IsGlass == (theme == "lilac-glass"), $"Ui.IsGlass esperaba {theme == "lilac-glass"} y obtuvo {Ui.IsGlass}.");
            if (model.Settings.Logo == BrandingCatalog.AutoLogo && theme is "lilac-glass" or "lilac-clay" or "lilac-minimal")
            {
                string expectedPng = ThemeStartup.Light ? "Openfy-lilac-light.png" : "Openfy-lilac.png";
                Require(ThemeStartup.Logo.IcoPath.EndsWith("Openfy-lilac.ico", StringComparison.OrdinalIgnoreCase), $"El tema {theme} no seleccionó Openfy-lilac.ico.");
                Require(ThemeStartup.Logo.PngPath.EndsWith(expectedPng, StringComparison.OrdinalIgnoreCase), $"El tema {theme}/{ThemeStartup.Resolved} no seleccionó {expectedPng}.");
            }
            var expectedColor = Ui.Brush(expectedHex).Color;
            var actualBg = ((SolidColorBrush)Resources["OpenfyBackground"]).Color;
            Require(actualBg == expectedColor, $"OpenfyBackground esperaba {expectedHex} y obtuvo {actualBg}.");
            Require(main.AppWindow.TitleBar.BackgroundColor == expectedColor, $"TitleBar esperaba {expectedHex} y obtuvo {main.AppWindow.TitleBar.BackgroundColor}.");
        }
        async Task Cycle()
        {
            await SwitchTo(Themes.ClassicId, "dark", ThemePalette.Classic.Bg);
            await SwitchTo(Themes.ClassicId, "light", Themes.Get(Themes.ClassicId, "light").Bg);
            await SwitchTo("lilac-glass", "dark", Themes.Get("lilac-glass", "dark").Bg);
            await SwitchTo("lilac-glass", "light", Themes.Get("lilac-glass", "light").Bg);
            await SwitchTo("lilac-clay", "dark", Themes.Get("lilac-clay", "dark").Bg);
            await SwitchTo("lilac-clay", "light", Themes.Get("lilac-clay", "light").Bg);
            await SwitchTo("lilac-minimal", "dark", Themes.Get("lilac-minimal", "dark").Bg);
            await SwitchTo("lilac-minimal", "light", Themes.Get("lilac-minimal", "light").Bg);
        }
        for (int i = 0; i < 2; i++) await Cycle();
        await SwitchTo(Themes.ClassicId, "light", Themes.Get(Themes.ClassicId, "light").Bg);
        await main!.VerifyLightModeAppearanceAsync();
        await SwitchTo("lilac-glass", "light", Themes.Get("lilac-glass", "light").Bg);
        await main!.VerifyLightModeAppearanceAsync();
        await SwitchTo("lilac-clay", "dark", Themes.Get("lilac-clay", "dark").Bg);
        main!.VerifyOpaqueAppearance();
        await SwitchTo("lilac-clay", "light", Themes.Get("lilac-clay", "light").Bg);
        await main!.VerifyLightModeAppearanceAsync();
        string systemResolved = ThemeStartup.SystemDark() ? "dark" : "light";
        if (systemResolved == "dark") await SwitchTo("lilac-clay", "light", Themes.Get("lilac-clay", "light").Bg);
        else await SwitchTo("lilac-clay", "dark", Themes.Get("lilac-clay", "dark").Bg);
        await SwitchTo("lilac-clay", Themes.SystemMode, Themes.Get("lilac-clay", systemResolved).Bg);
        main!.VerifyOpaqueAppearance();
        steps["lightModeContrastAndGlass"] = true;
        steps["lilacClayOpaque"] = true;
        foreach (string mode in new[] { "dark", "light" })
        {
            await SwitchTo("lilac-minimal", mode, Themes.Get("lilac-minimal", mode).Bg);
            main!.VerifyOpaqueAppearance();
        }
        steps["lilacMinimalOpaqueAndDocked"] = true;
        await SwitchTo(initialTheme, initialMode, initialBgHex);
        await Task.Delay(500);
        GC.Collect(GC.MaxGeneration, GCCollectionMode.Aggressive, blocking: true, compacting: true);
        GC.WaitForPendingFinalizers();
        GC.Collect(GC.MaxGeneration, GCCollectionMode.Aggressive, blocking: true, compacting: true);
        await Task.Delay(250);
        GC.Collect(GC.MaxGeneration, GCCollectionMode.Aggressive, blocking: true, compacting: true);
        using var process = System.Diagnostics.Process.GetCurrentProcess(); process.Refresh();
        long beforeBytes = process.PrivateMemorySize64; int beforeHandles = process.HandleCount, beforeThreads = process.Threads.Count;
        for (int i = 0; i < 4; i++) await Cycle();
        await SwitchTo(initialTheme, initialMode, initialBgHex);
        await Task.Delay(500);
        GC.Collect(GC.MaxGeneration, GCCollectionMode.Aggressive, blocking: true, compacting: true);
        GC.WaitForPendingFinalizers();
        GC.Collect(GC.MaxGeneration, GCCollectionMode.Aggressive, blocking: true, compacting: true);
        await Task.Delay(250);
        GC.Collect(GC.MaxGeneration, GCCollectionMode.Aggressive, blocking: true, compacting: true);
        process.Refresh();
        Require(((SolidColorBrush)Resources["OpenfyBackground"]).Color == originalBg, "No se restauró el color original.");
        Require(model.Playing && model.Engine.Position > startPosition, "El cambio de tema interrumpió la reproducción.");
        int leaked = oldWindows.Count(reference => reference.TryGetTarget(out _));
        long handleDelta = process.HandleCount - beforeHandles, threadDelta = process.Threads.Count - beforeThreads;
        double privateDeltaMiB = (process.PrivateMemorySize64 - beforeBytes) / 1048576d;
        steps["themeSwitch"] = new { cycles = 6, retainedOldWindows = leaked, handleDelta, threadDelta, privateDeltaMiB };
        Require(leaked <= 1 && handleDelta < 32 && threadDelta < 8 && privateDeltaMiB < 32, $"El cambio de tema acumuló recursos: retained={leaked}, handles={handleDelta}, threads={threadDelta}, MiB={privateDeltaMiB:F1}.");
    }
}
