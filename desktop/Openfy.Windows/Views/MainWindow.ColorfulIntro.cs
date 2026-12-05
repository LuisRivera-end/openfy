using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Openfy.Core;
using Openfy.Windows.Services;

namespace Openfy.Windows.Views;

/// <summary>
/// The animated «Colorful» presentation (release intro "colorful", Openfy 0.9.0, v3 choreography — 18 s at 80 BPM),
/// played once before the Novedades dialog. Driven by a single <see cref="CompositionTarget.Rendering"/> clock over
/// <see cref="CompositeTransform"/>, <see cref="PlaneProjection"/>, <see cref="UIElement.Opacity"/> and reusable brushes.
/// Features a faithful device-adapted Openfy Inicio showcase morphing through Glass, Clay and Minimal with real palette
/// tokens, bilingual (ES/EN) copy, synchronized 80 BPM audio, and touch/click-revealed Skip + Mute controls.
/// </summary>
public sealed partial class MainWindow
{
    private Task PlayColorfulIntroAsync(ReleaseNote release, bool force = false)
    {
        var done = new TaskCompletionSource();
        if (root.XamlRoot == null) { done.SetResult(); return done.Task; }
        bool reduced = !MotionUi.RichMotion && !force;
        bool isEn = I18n.CurrentLocale.StartsWith("en", StringComparison.OrdinalIgnoreCase);
        string langKey = isEn ? "en" : "es";
        static string L(string key, params (string Key, object? Value)[] args) => I18n.T(key, args);

        string[] spectrum = Palette.Presets.Select(p => p.Seed).ToArray();
        var overlay = new Grid { Background = Ui.Brush("#0B0A10"), IsTabStop = true };
        Grid.SetRowSpan(overlay, 99); Grid.SetColumnSpan(overlay, 99);
        Canvas.SetZIndex(overlay, 1000);
        AutomationProperties.SetName(overlay, L("colorfulIntro.dialogAria"));

        // Ambient colour blobs drifting behind everything.
        var blobs = new Grid { IsHitTestVisible = false };
        var blobSpecs = new (string Color, HorizontalAlignment H, VerticalAlignment V, double Size, double Period, double SignX, double SignY)[]
        {
            (spectrum[9], HorizontalAlignment.Left, VerticalAlignment.Top, 520, 4.8, 1, 1),
            (spectrum[6], HorizontalAlignment.Right, VerticalAlignment.Top, 460, 5.4, -1, 1),
            (spectrum[2], HorizontalAlignment.Left, VerticalAlignment.Bottom, 480, 5.9, 1, -1),
            (spectrum[0], HorizontalAlignment.Right, VerticalAlignment.Bottom, 540, 6.4, -1, -1),
        };
        var blobElements = new List<Ellipse>();
        foreach (var (color, h, v, size, _, _, _) in blobSpecs)
        {
            var c = Ui.Brush(color).Color;
            var fill = new RadialGradientBrush();
            fill.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(148, c.R, c.G, c.B), Offset = 0 });
            fill.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(0, c.R, c.G, c.B), Offset = 1 });
            var blob = new Ellipse { Width = size, Height = size, Fill = fill, HorizontalAlignment = h, VerticalAlignment = v, Margin = new(-size / 4), Opacity = 0 };
            blobs.Children.Add(blob); blobElements.Add(blob);
        }
        overlay.Children.Add(blobs);

        // Ignition spark, logo halo, and dual shockwave rings.
        var whiteColor = Ui.Brush("#FFFFFF").Color;
        var baseInkColor = Ui.Brush("#C8C4D4").Color;
        var ignitionDot = new Ellipse
        {
            Width = 22, Height = 22, Fill = new SolidColorBrush(whiteColor),
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
            IsHitTestVisible = false, Opacity = 0,
        };
        var haloColor = Ui.Brush(spectrum[0]).Color;
        var logoHaloBrush = new RadialGradientBrush();
        logoHaloBrush.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(200, haloColor.R, haloColor.G, haloColor.B), Offset = 0 });
        logoHaloBrush.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(90, whiteColor.R, whiteColor.G, whiteColor.B), Offset = 0.45 });
        logoHaloBrush.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(0, haloColor.R, haloColor.G, haloColor.B), Offset = 1 });
        var logoHalo = new Ellipse
        {
            Width = 240, Height = 240, Fill = logoHaloBrush,
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
            IsHitTestVisible = false, Opacity = 0,
        };
        var ring1 = new Ellipse
        {
            Width = 120, Height = 120, Stroke = Ui.Brush(spectrum[9]), StrokeThickness = 2,
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
            IsHitTestVisible = false, Opacity = 0,
        };
        var ring2 = new Ellipse
        {
            Width = 120, Height = 120, Stroke = Ui.Brush(spectrum[3]), StrokeThickness = 2,
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
            IsHitTestVisible = false, Opacity = 0,
        };
        overlay.Children.Add(logoHalo);
        overlay.Children.Add(ring1);
        overlay.Children.Add(ring2);
        overlay.Children.Add(ignitionDot);

        var logo = new Image { Width = 124, Height = 124, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, IsHitTestVisible = false, Opacity = 0 };
        Branding.SetLogoImage(logo, ThemeStartup.Logo.PngPath);
        var kicker = new TextBlock
        {
            Text = L("colorfulIntro.kicker", ("version", release.Version)),
            FontSize = 14, CharacterSpacing = 120, Foreground = Ui.Brush("#C8C4D4"),
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
            Margin = new(0, -142, 0, 0), IsHitTestVisible = false, Opacity = 0,
        };
        var subtitle = new TextBlock
        {
            Text = L("colorfulIntro.subtitle").ToUpperInvariant(),
            FontSize = 17, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, CharacterSpacing = 220,
            Foreground = Ui.Brush("#E4E0F0"),
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
            Margin = new(0, 146, 0, 0), IsHitTestVisible = false, Opacity = 0,
        };

        // 3D scattered «Colorful» letters with diagonal sheen and colour wave.
        var title = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, IsHitTestVisible = false };
        var letterSeeds = new[] { spectrum[9], spectrum[8], spectrum[6], spectrum[5], spectrum[3], spectrum[2], spectrum[1], spectrum[0] };
        var letters = new List<(Grid Box, TextBlock Base, TextBlock Paint, LinearGradientBrush ShimmerBrush, GradientStop PeakStop, global::Windows.UI.Color TargetColor)>();
        const string word = "Colorful";
        for (int i = 0; i < word.Length; i++)
        {
            string ch = word[i].ToString();
            var targetColor = Ui.Brush(letterSeeds[i]).Color;
            var shimmerBrush = new LinearGradientBrush
            {
                StartPoint = new(0, 0), EndPoint = new(1, 0.36),
                GradientStops =
                {
                    new GradientStop { Color = baseInkColor, Offset = 0 },
                    new GradientStop { Color = baseInkColor, Offset = 0.01 },
                    new GradientStop { Color = baseInkColor, Offset = 0.02 },
                    new GradientStop { Color = baseInkColor, Offset = 0.03 },
                    new GradientStop { Color = baseInkColor, Offset = 1 },
                },
            };
            var baseText = new TextBlock { Text = ch, FontSize = 96, FontWeight = Microsoft.UI.Text.FontWeights.Bold, Foreground = shimmerBrush };
            var paintText = new TextBlock { Text = ch, FontSize = 96, FontWeight = Microsoft.UI.Text.FontWeights.Bold, Foreground = new SolidColorBrush(targetColor), Opacity = 0 };
            var box = new Grid { Projection = new PlaneProjection { CenterOfRotationX = 0.5, CenterOfRotationY = 0.5 }, Opacity = 0 };
            box.Children.Add(baseText);
            box.Children.Add(paintText);
            title.Children.Add(box);
            letters.Add((box, baseText, paintText, shimmerBrush, shimmerBrush.GradientStops[2], targetColor));
        }
        AutomationProperties.SetName(title, "Colorful");
        overlay.Children.Add(logo); overlay.Children.Add(kicker); overlay.Children.Add(title); overlay.Children.Add(subtitle);

        // =============================================================================================================
        // FAITHFUL DESKTOP OPENFY SHOWCASE (Glass -> Clay -> Minimal, 4 presets x 0.75 s each on 80 BPM grid)
        // =============================================================================================================
        string[] showcaseStyleIds = ["glass", "clay", "minimal"];
        string[] cyclePresetIds = ["lilac", "blue", "mint", "pink"];
        var showcaseEvents = new List<(double At, IntroShowcasePalette Palette)>();
        for (int si = 0; si < showcaseStyleIds.Length; si++)
        {
            string styleId = showcaseStyleIds[si];
            string styleSub = L($"settings.personalization.themes.{styleId}.philosophy");
            var styleRef = Themes.Reference(styleId, "dark");
            var clayRefBase = Themes.Reference("clay", "dark");
            double blockStart = IntroShowStart + si * 4 * IntroBeat;
            for (int pi = 0; pi < cyclePresetIds.Length; pi++)
            {
                var preset = Palette.Presets.FirstOrDefault(p => p.Id == cyclePresetIds[pi]) ?? Palette.Presets[0];
                var transferred = Palette.Transfer(styleRef.Tokens, styleRef.Clay, preset.Seed);
                var clayTransferred = transferred.Clay ?? Palette.Transfer(clayRefBase.Tokens, clayRefBase.Clay, preset.Seed).Clay!;
                var tk = transferred.Tokens;
                string borderHex = tk.GetValueOrDefault("glassBorder") is { Length: > 0 } gb && gb.StartsWith('#') ? gb : tk["line"];
                string colorName = preset.Name.GetValueOrDefault(langKey, preset.Id);
                showcaseEvents.Add((blockStart + pi * IntroBeat, new IntroShowcasePalette(
                    StyleId: styleId,
                    ColorName: colorName,
                    Subtitle: styleSub,
                    Bg: Ui.Brush(tk["bg"]).Color,
                    Surface: Ui.Brush(tk["surface"]).Color,
                    Raised: Ui.Brush(tk["raised"]).Color,
                    Sidebar: Ui.Brush(tk["sidebarGlass"]).Color,
                    Player: Ui.Brush(tk["playerGlass"]).Color,
                    Tile: Ui.Brush(tk["tile"]).Color,
                    Text: Ui.Brush(tk["text"]).Color,
                    TextStrong: Ui.Brush(tk["textStrong"]).Color,
                    TextMuted: Ui.Brush(tk["textMuted"]).Color,
                    Accent: Ui.Brush(tk["accent"]).Color,
                    OnAccent: Ui.Brush(tk["onAccent"]).Color,
                    Line: Ui.Brush(tk["line"]).Color,
                    Border: Ui.Brush(borderHex).Color,
                    Well: Ui.Brush(clayTransferred.Well).Color,
                    ClayBoundary: Ui.Brush(clayTransferred.Boundary).Color,
                    Pebble: Ui.Brush(clayTransferred.Pebble.Fill).Color)));
            }
        }

        // Reusable dynamic brushes updated in-place each frame (zero allocations during Rendering).
        var firstPal = showcaseEvents[0].Palette;
        var bBg = new SolidColorBrush(firstPal.Bg);
        var bSurface = new SolidColorBrush(firstPal.Surface);
        var bRaised = new SolidColorBrush(firstPal.Raised);
        var bSidebar = new SolidColorBrush(firstPal.Sidebar);
        var bPlayer = new SolidColorBrush(firstPal.Player);
        var bTile = new SolidColorBrush(firstPal.Tile);
        var bText = new SolidColorBrush(firstPal.Text);
        var bTextStrong = new SolidColorBrush(firstPal.TextStrong);
        var bTextMuted = new SolidColorBrush(firstPal.TextMuted);
        var bAccent = new SolidColorBrush(firstPal.Accent);
        var bOnAccent = new SolidColorBrush(firstPal.OnAccent);
        var bLine = new SolidColorBrush(firstPal.Line);
        var bBorder = new SolidColorBrush(firstPal.Border);
        var bActiveNavBg = new SolidColorBrush(firstPal.Raised);
        var bActiveNavBorder = new SolidColorBrush(global::Windows.UI.Color.FromArgb(0, 0, 0, 0));
        var bSearchBg = new SolidColorBrush(firstPal.Surface);
        var bSearchBorder = new SolidColorBrush(firstPal.Border);
        var bFavBg = new SolidColorBrush(firstPal.Accent);
        var bFavFg = new SolidColorBrush(firstPal.OnAccent);
        var bFavBorder = new SolidColorBrush(global::Windows.UI.Color.FromArgb(0, 0, 0, 0));
        var bPlayBg = new SolidColorBrush(firstPal.Accent);
        var bAmbientBrush = new RadialGradientBrush { Center = new(0.75, 0.82), GradientOrigin = new(0.75, 0.82), RadiusX = 0.65, RadiusY = 0.65 };
        bAmbientBrush.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(52, firstPal.Accent.R, firstPal.Accent.G, firstPal.Accent.B), Offset = 0 });
        bAmbientBrush.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(0, firstPal.Accent.R, firstPal.Accent.G, firstPal.Accent.B), Offset = 1 });
        var bAuraBrush = new RadialGradientBrush();
        bAuraBrush.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(80, firstPal.Accent.R, firstPal.Accent.G, firstPal.Accent.B), Offset = 0 });
        bAuraBrush.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(0, firstPal.Accent.R, firstPal.Accent.G, firstPal.Accent.B), Offset = 1 });

        var iconFont = new FontFamily("Segoe Fluent Icons");
        FontIcon Glyph(string code, double size, Brush fg) => new()
        {
            FontFamily = iconFont, Glyph = code, FontSize = size, Foreground = fg,
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
        };

        // HUD pill above the Openfy window
        var hudPills = new Dictionary<string, (Border Pill, TextBlock Label)>();
        var hudStylesRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
        foreach (string sid in showcaseStyleIds)
        {
            var lbl = new TextBlock { Text = L($"settings.personalization.themes.{sid}.name"), FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Ui.Brush("#F4F0FB8C") };
            var pill = new Border { CornerRadius = new(14), Padding = new(13, 5, 13, 5), Child = lbl };
            hudStylesRow.Children.Add(pill);
            hudPills[sid] = (pill, lbl);
        }
        var hudSubText = new TextBlock { Text = firstPal.Subtitle, FontSize = 12, Foreground = Ui.Brush("#F4F0FB9E"), VerticalAlignment = VerticalAlignment.Center, Margin = new(0, 0, 10, 0) };
        var hudColorDot = new Ellipse { Width = 10, Height = 10, Fill = bAccent, VerticalAlignment = VerticalAlignment.Center };
        var hudColorText = new TextBlock { Text = firstPal.ColorName, FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Ui.Brush("#F4F0FB"), MinWidth = 48, VerticalAlignment = VerticalAlignment.Center };
        var hudColorChip = new Border
        {
            CornerRadius = new(14), Padding = new(10, 5, 13, 5),
            Background = Ui.Brush("#FFFFFF12"), BorderBrush = Ui.Brush("#FFFFFF1A"), BorderThickness = new(1),
            Child = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { hudColorDot, hudColorText } },
        };
        var hudRight = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center, Children = { hudSubText, hudColorChip } };
        var hudGrid = new Grid();
        hudGrid.Children.Add(hudStylesRow);
        hudRight.HorizontalAlignment = HorizontalAlignment.Right;
        hudGrid.Children.Add(hudRight);
        var hudBar = new Border
        {
            Width = 900, CornerRadius = new(21), Padding = new(10, 7, 10, 7),
            Background = Ui.Brush("#14111CC2"), BorderBrush = Ui.Brush("#FFFFFF24"), BorderThickness = new(1),
            Child = hudGrid,
        };

        // Faithful Desktop Openfy Window (900 x 516 inside a Viewbox so it scales cleanly on any window size)
        var sidebar = new Border { Width = 200, Background = bSidebar, BorderBrush = bLine, BorderThickness = new(0, 0, 1, 0), Padding = new(12, 12, 12, 10) };
        var sideContent = new Grid();
        sideContent.RowDefinitions.Add(new() { Height = GridLength.Auto });
        sideContent.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });
        sideContent.RowDefinitions.Add(new() { Height = GridLength.Auto });

        var brandRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new(4, 0, 0, 10) };
        var miniLogo = new Ellipse { Width = 20, Height = 20, Fill = bAccent, Stroke = bBg, StrokeThickness = 3, VerticalAlignment = VerticalAlignment.Center };
        var brandTitle = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        brandTitle.Children.Add(new TextBlock { Text = "openfy", FontSize = 19, FontWeight = Microsoft.UI.Text.FontWeights.ExtraBold, Foreground = bTextStrong });
        brandTitle.Children.Add(new TextBlock { Text = ".", FontSize = 19, FontWeight = Microsoft.UI.Text.FontWeights.ExtraBold, Foreground = bAccent });
        brandRow.Children.Add(miniLogo); brandRow.Children.Add(brandTitle);
        sideContent.Children.Add(brandRow);

        var sideMiddle = new StackPanel { Spacing = 3 };
        var activeNavBar = new Border { Width = 3, Height = 16, CornerRadius = new(2), Background = bAccent, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center };
        var activeNavText = new TextBlock { Text = L("nav.home"), FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = bTextStrong, Margin = new(10, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
        var activeNavInner = new Grid();
        activeNavInner.Children.Add(activeNavBar); activeNavInner.Children.Add(activeNavText);
        var activeNavPill = new Border { Height = 30, CornerRadius = new(10), Background = bActiveNavBg, BorderBrush = bActiveNavBorder, BorderThickness = new(1), Padding = new(8, 0, 10, 0), Child = activeNavInner };
        sideMiddle.Children.Add(activeNavPill);
        sideMiddle.Children.Add(new Border { Height = 28, Padding = new(16, 0, 8, 0), Child = new TextBlock { Text = L("library.title"), FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = bTextMuted, VerticalAlignment = VerticalAlignment.Center } });
        sideMiddle.Children.Add(new Border { Height = 1, Background = bLine, Margin = new(2, 5, 2, 5) });
        sideMiddle.Children.Add(new TextBlock { Text = L("nav.yourCollection"), FontSize = 10.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = bTextMuted, Margin = new(6, 0, 0, 4) });

        var favTile = new Border
        {
            Width = 26, Height = 26, CornerRadius = new(7), Background = bFavBg, BorderBrush = bFavBorder, BorderThickness = new(1),
            Child = Glyph("\uEB52", 12, bFavFg),
        };
        Border ColTile(string glyph) => new()
        {
            Width = 26, Height = 26, CornerRadius = new(7), Background = bTile, BorderBrush = bLine, BorderThickness = new(1),
            Child = Glyph(glyph, 11, bText),
        };
        StackPanel ColRow(Border tile, string nameText, string subText)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new(4, 2, 4, 2) };
            var copy = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            copy.Children.Add(new TextBlock { Text = nameText, FontSize = 11.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = bTextStrong, TextTrimming = TextTrimming.CharacterEllipsis, MaxLines = 1 });
            copy.Children.Add(new TextBlock { Text = subText, FontSize = 9.5, Foreground = bTextMuted, TextTrimming = TextTrimming.CharacterEllipsis, MaxLines = 1 });
            row.Children.Add(tile); row.Children.Add(copy);
            return row;
        }
        var colTile1 = ColTile("\uE8D6");
        var colTile3 = ColTile("\uE896");
        sideMiddle.Children.Add(ColRow(colTile1, L("nav.mostPlayed"), L("nav.historySubtitle")));
        sideMiddle.Children.Add(ColRow(favTile, L("nav.favorites"), L("counts.song_other", ("count", 48))));
        sideMiddle.Children.Add(ColRow(colTile3, L("nav.downloads"), L("nav.onThisDevice")));

        sideMiddle.Children.Add(new TextBlock { Text = L("colorfulIntro.playlistHintTitle"), FontSize = 10.5, FontWeight = Microsoft.UI.Text.FontWeights.Bold, Foreground = bTextStrong, Margin = new(6, 7, 0, 0) });
        sideMiddle.Children.Add(new TextBlock { Text = L("colorfulIntro.playlistHintSub"), FontSize = 9.5, Foreground = bTextMuted, Margin = new(6, 0, 0, 4) });
        var createBtn = new Border
        {
            HorizontalAlignment = HorizontalAlignment.Left, Margin = new(4, 2, 0, 0),
            CornerRadius = new(13), Padding = new(12, 5, 12, 5),
            Background = bRaised, BorderBrush = bBorder, BorderThickness = new(1),
            Child = new TextBlock { Text = L("collection.createPlaylist"), FontSize = 10.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = bTextStrong },
        };
        sideMiddle.Children.Add(createBtn);
        Grid.SetRow(sideMiddle, 1);
        sideContent.Children.Add(sideMiddle);

        var sideFooter = new StackPanel { Spacing = 3, Padding = new(4, 6, 4, 0), BorderBrush = bLine, BorderThickness = new(0, 1, 0, 0) };
        sideFooter.Children.Add(new TextBlock { Text = L("nav.settings"), FontSize = 11, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = bTextMuted });
        var pcStatus = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        pcStatus.Children.Add(new Ellipse { Width = 6, Height = 6, Fill = bAccent, VerticalAlignment = VerticalAlignment.Center });
        pcStatus.Children.Add(new TextBlock { Text = L("connection.pcConnected"), FontSize = 10, Foreground = bTextMuted });
        sideFooter.Children.Add(pcStatus);
        Grid.SetRow(sideFooter, 2);
        sideContent.Children.Add(sideFooter);
        sidebar.Child = sideContent;

        // Top bar inside desktop window
        var searchRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        searchRow.Children.Add(Glyph("\uE721", 12, bTextMuted));
        searchRow.Children.Add(new TextBlock { Text = L("home.welcomeTitle"), FontSize = 11.5, Foreground = bTextMuted, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis });
        var searchBox = new Border
        {
            Width = 248, Height = 32, CornerRadius = new(16), Background = bSearchBg, BorderBrush = bSearchBorder, BorderThickness = new(1),
            Padding = new(12, 0, 12, 0), HorizontalAlignment = HorizontalAlignment.Left,
            Child = searchRow,
        };
        var importBtn = new Border
        {
            Height = 30, CornerRadius = new(15), Background = bRaised, BorderBrush = bBorder, BorderThickness = new(1), Padding = new(12, 0, 12, 0),
            Child = new TextBlock { Text = "+ " + L("home.importMusic"), FontSize = 11, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = bTextStrong, VerticalAlignment = VerticalAlignment.Center },
        };
        var gearBtn = new Border
        {
            Width = 30, Height = 30, CornerRadius = new(15), Background = bRaised, BorderBrush = bBorder, BorderThickness = new(1),
            Child = Glyph("\uE713", 13, bText),
        };
        var topRight = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Right, Children = { importBtn, gearBtn } };
        var topBarGrid = new Grid();
        topBarGrid.Children.Add(searchBox);
        topBarGrid.Children.Add(topRight);
        var topBar = new Border { BorderBrush = bLine, BorderThickness = new(0, 0, 0, 1), Padding = new(18, 10, 18, 10), Child = topBarGrid };

        // Main Inicio shelves: 4 vertical 4:5 featured Sugerencias cards + Lanzamientos row
        var bodyStack = new StackPanel { Spacing = 8, Margin = new(18, 10, 18, 72) };
        bodyStack.Children.Add(new TextBlock { Text = L("home.title"), FontSize = 21, FontWeight = Microsoft.UI.Text.FontWeights.Bold, Foreground = bTextStrong });

        var sugHead = new Grid();
        sugHead.Children.Add(new TextBlock { Text = L("home.suggestionsTitle"), FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.Bold, Foreground = bTextStrong });
        sugHead.Children.Add(new TextBlock { Text = L("common.refresh") + "   ‹  ›", FontSize = 11, Foreground = bTextMuted, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center });
        bodyStack.Children.Add(sugHead);

        var featuredGrid = new Grid { ColumnSpacing = 10 };
        var featuredCards = new List<Border>();
        Border? featuredPlayBadge = null;
        var featuredSpecs = new (string Title, string Artist, string TopHex, string BotHex, string SurfaceHex, bool HasPlay)[]
        {
            ("Ondas de Verano", "Openfy Sessions", "#3B5998", "#6D59A8", "#1F2338", true),
            ("Sol de Medianoche", "Alba Norte", "#A8523E", "#D88F52", "#361E17", false),
            ("Eco Cristal", "Viento Sur", "#1B5C58", "#48A999", "#132A29", false),
            ("Pulso Nocturno", "Mirador", "#6E2B58", "#C86490", "#321728", false),
        };
        for (int i = 0; i < featuredSpecs.Length; i++)
        {
            featuredGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            var sp = featuredSpecs[i];
            var artBrush = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(1, 1) };
            artBrush.GradientStops.Add(new GradientStop { Color = Ui.Brush(sp.TopHex).Color, Offset = 0 });
            artBrush.GradientStops.Add(new GradientStop { Color = Ui.Brush(sp.BotHex).Color, Offset = 1 });
            var cardInner = new Grid { Background = Ui.Brush(sp.SurfaceHex) };
            cardInner.RowDefinitions.Add(new() { Height = new(118) });
            cardInner.RowDefinitions.Add(new() { Height = new(46) });
            var cover = new Grid { Background = artBrush };
            if (sp.HasPlay)
            {
                featuredPlayBadge = new Border
                {
                    Width = 26, Height = 26, CornerRadius = new(13), Background = bPlayBg,
                    HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top, Margin = new(8),
                    Child = Glyph("\uE768", 11, bOnAccent),
                };
                cover.Children.Add(featuredPlayBadge);
            }
            cardInner.Children.Add(cover);
            var copy = new StackPanel { Margin = new(10, 6, 10, 6), VerticalAlignment = VerticalAlignment.Center };
            copy.Children.Add(new TextBlock { Text = sp.Title, FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.Bold, Foreground = new SolidColorBrush(whiteColor), TextTrimming = TextTrimming.CharacterEllipsis });
            copy.Children.Add(new TextBlock { Text = sp.Artist, FontSize = 10, Foreground = Ui.Brush("#FFFFFFCC"), TextTrimming = TextTrimming.CharacterEllipsis });
            Grid.SetRow(copy, 1);
            cardInner.Children.Add(copy);
            var fCard = new Border { CornerRadius = new(11), BorderBrush = bBorder, BorderThickness = new(1), Child = cardInner };
            Grid.SetColumn(fCard, i);
            featuredGrid.Children.Add(fCard);
            featuredCards.Add(fCard);
        }
        bodyStack.Children.Add(featuredGrid);

        int relYear = DateTime.Now.Year;
        bodyStack.Children.Add(new TextBlock { Text = L("home.releasesOfYear", ("year", relYear)), FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.Bold, Foreground = bTextStrong, Margin = new(0, 2, 0, 0) });

        var relGrid = new Grid { ColumnSpacing = 9 };
        var relCards = new List<Border>();
        var relSpecs = new (string Title, string Sub, string HexA, string HexB)[]
        {
            ("Horizonte", $"Nube Azul · {relYear}", "#3B5284", "#7C93C3"),
            ("Luz de Noche", $"Marea · {relYear}", "#7C3F58", "#D17A88"),
            ("Bosque Claro", $"Trébol · {relYear}", "#2D6A4F", "#74C69D"),
            ("Ámbar Vivo", $"Estación 9 · {relYear}", "#8C5A2B", "#E2B068"),
            ("Cielo Lila", $"Brisa · {relYear}", "#4B3B75", "#9F86C0"),
        };
        for (int i = 0; i < relSpecs.Length; i++)
        {
            relGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            var rs = relSpecs[i];
            var rBrush = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(1, 1) };
            rBrush.GradientStops.Add(new GradientStop { Color = Ui.Brush(rs.HexA).Color, Offset = 0 });
            rBrush.GradientStops.Add(new GradientStop { Color = Ui.Brush(rs.HexB).Color, Offset = 1 });
            var rStack = new StackPanel { Spacing = 4 };
            rStack.Children.Add(new Border { Height = 58, CornerRadius = new(6), Background = rBrush });
            rStack.Children.Add(new TextBlock { Text = rs.Title, FontSize = 10.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = bTextStrong, TextTrimming = TextTrimming.CharacterEllipsis });
            rStack.Children.Add(new TextBlock { Text = rs.Sub, FontSize = 9, Foreground = bTextMuted, TextTrimming = TextTrimming.CharacterEllipsis });
            var rCard = new Border { CornerRadius = new(9), Background = bSurface, BorderBrush = bLine, BorderThickness = new(1), Padding = new(6), Child = rStack };
            Grid.SetColumn(rCard, i);
            relGrid.Children.Add(rCard);
            relCards.Add(rCard);
        }
        bodyStack.Children.Add(relGrid);

        var mainCol = new Grid();
        mainCol.RowDefinitions.Add(new() { Height = GridLength.Auto });
        mainCol.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });
        mainCol.Children.Add(topBar);
        Grid.SetRow(bodyStack, 1);
        mainCol.Children.Add(bodyStack);

        // Desktop PlayerBar (morphs between floating pill in Glass/Clay and docked full-width bar in Minimal)
        var playBtn = new Border
        {
            Width = 32, Height = 32, CornerRadius = new(16), Background = bPlayBg,
            Child = Glyph("\uE769", 12, bOnAccent),
        };
        var playerProgressFill = new Border { Height = 3.5, CornerRadius = new(2), Background = bAccent, HorizontalAlignment = HorizontalAlignment.Left, Width = 72 };
        var playerProgressTrack = new Border { Height = 3.5, CornerRadius = new(2), Background = bLine, Child = playerProgressFill };
        var playerInfo = new StackPanel { Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
        var playerTitles = new Grid();
        playerTitles.Children.Add(new TextBlock { Text = "Ondas de Verano", FontSize = 11.5, FontWeight = Microsoft.UI.Text.FontWeights.Bold, Foreground = bTextStrong });
        playerTitles.Children.Add(new TextBlock { Text = "Openfy Sessions", FontSize = 10, Foreground = bTextMuted, HorizontalAlignment = HorizontalAlignment.Right });
        playerInfo.Children.Add(playerTitles);
        playerInfo.Children.Add(playerProgressTrack);

        var playerThumbBrush = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(1, 1) };
        playerThumbBrush.GradientStops.Add(new GradientStop { Color = Ui.Brush("#3B5998").Color, Offset = 0 });
        playerThumbBrush.GradientStops.Add(new GradientStop { Color = Ui.Brush("#6D59A8").Color, Offset = 1 });
        var playerInner = new Grid { ColumnSpacing = 12 };
        playerInner.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        playerInner.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        playerInner.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        playerInner.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var transport = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, VerticalAlignment = VerticalAlignment.Center };
        transport.Children.Add(Glyph("\uE892", 12, bText));
        transport.Children.Add(playBtn);
        transport.Children.Add(Glyph("\uE893", 12, bText));
        playerInner.Children.Add(transport);
        var pThumb = new Border { Width = 32, Height = 32, CornerRadius = new(7), Background = playerThumbBrush, VerticalAlignment = VerticalAlignment.Center };
        Grid.SetColumn(pThumb, 1); playerInner.Children.Add(pThumb);
        Grid.SetColumn(playerInfo, 2); playerInner.Children.Add(playerInfo);
        var pTools = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, VerticalAlignment = VerticalAlignment.Center };
        pTools.Children.Add(Glyph("\uE90B", 13, bTextMuted));
        pTools.Children.Add(Glyph("\uE767", 13, bTextMuted));
        Grid.SetColumn(pTools, 3); playerInner.Children.Add(pTools);

        var playerBar = new Border
        {
            Width = 430, Height = 52, CornerRadius = new(26), Padding = new(14, 0, 14, 0),
            Background = bPlayer, BorderBrush = bBorder, BorderThickness = new(1),
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom,
            Margin = new(200, 0, 0, 12), Child = playerInner,
        };

        var desktopAmbient = new Border { Background = bAmbientBrush, IsHitTestVisible = false };
        var morphSheenBrush = new LinearGradientBrush
        {
            StartPoint = new(0, 0), EndPoint = new(1, 0.36),
            GradientStops =
            {
                new GradientStop { Color = global::Windows.UI.Color.FromArgb(0, 255, 255, 255), Offset = 0 },
                new GradientStop { Color = global::Windows.UI.Color.FromArgb(72, 255, 255, 255), Offset = 0.14 },
                new GradientStop { Color = global::Windows.UI.Color.FromArgb(0, 255, 255, 255), Offset = 0.28 },
            },
        };
        var morphSheen = new Border { Background = morphSheenBrush, IsHitTestVisible = false, Opacity = 0 };

        var desktopShellGrid = new Grid();
        desktopShellGrid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        desktopShellGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        Grid.SetColumnSpan(desktopAmbient, 2);
        desktopShellGrid.Children.Add(desktopAmbient);
        desktopShellGrid.Children.Add(sidebar);
        Grid.SetColumn(mainCol, 1);
        desktopShellGrid.Children.Add(mainCol);
        Grid.SetColumnSpan(playerBar, 2);
        desktopShellGrid.Children.Add(playerBar);
        Grid.SetColumnSpan(morphSheen, 2);
        desktopShellGrid.Children.Add(morphSheen);

        var desktopFrame = new Border
        {
            Width = 900, Height = 516, CornerRadius = new(22), Background = bBg,
            BorderBrush = bBorder, BorderThickness = new(1), Child = desktopShellGrid,
        };
        var deviceAura = new Border { Margin = new(-34), CornerRadius = new(42), Background = bAuraBrush, IsHitTestVisible = false };
        var deviceWrap = new Grid { Children = { deviceAura, desktopFrame } };

        var showcaseStack = new StackPanel { Spacing = 14, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        showcaseStack.Children.Add(hudBar);
        showcaseStack.Children.Add(deviceWrap);
        var showcaseHost = new Viewbox
        {
            Stretch = Stretch.Uniform, StretchDirection = StretchDirection.DownOnly,
            Margin = new(24, 20, 24, 20), MaxWidth = 960, MaxHeight = 620,
            IsHitTestVisible = false, Opacity = 0, Child = showcaseStack,
        };
        overlay.Children.Add(showcaseHost);

        // Final stage: Novedades + CTA + Credit
        var news = new StackPanel { Spacing = 14, Width = 520, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        var newsCards = new List<(Border Card, Border Dot, Border AccentBar)>();
        string[] highlightTexts = isEn
            ? [L("colorfulIntro.highlights.one"), L("colorfulIntro.highlights.two"), L("colorfulIntro.highlights.three")]
            : release.Items.Where(item => item.Type == "new").Take(3).Select(i => i.Text).ToArray();
        for (int i = 0; i < highlightTexts.Length; i++)
        {
            string itemColor = spectrum[(i * 4 + 1) % spectrum.Length];
            var dot = new Border { Width = 16, Height = 16, CornerRadius = new(4), Background = new SolidColorBrush(Ui.Brush(itemColor).Color), VerticalAlignment = VerticalAlignment.Top, Margin = new(0, 4, 0, 0), Opacity = 0 };
            var text = new TextBlock { Text = highlightTexts[i], FontSize = 14, TextWrapping = TextWrapping.Wrap, MaxLines = 3, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = Ui.Brush("#ECEAF2"), LineHeight = 20 };
            var row = new Grid { ColumnSpacing = 14, Margin = new(16) };
            row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            row.Children.Add(dot); Grid.SetColumn(text, 1); row.Children.Add(text);
            var accentBar = new Border
            {
                Width = 2.5, CornerRadius = new(1), Background = new SolidColorBrush(Ui.Brush(itemColor).Color),
                HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Stretch,
                Margin = new(0, 8, 0, 8), RenderTransformOrigin = new(0.5, 0.5),
            };
            var cardInner = new Grid();
            cardInner.Children.Add(accentBar); cardInner.Children.Add(row);
            var card = new Border { CornerRadius = new(16), Background = Ui.Brush("#FFFFFF12"), BorderBrush = Ui.Brush("#FFFFFF1F"), BorderThickness = new(1), Child = cardInner, Opacity = 0 };
            news.Children.Add(card); newsCards.Add((card, dot, accentBar));
        }

        var exploreWrap = new Grid { HorizontalAlignment = HorizontalAlignment.Center, Margin = new(0, 8, 0, 0), Opacity = 0 };
        var explore = new Button
        {
            Content = L("colorfulIntro.explore"), HorizontalAlignment = HorizontalAlignment.Center,
            MinWidth = 44, MinHeight = 44, Padding = new(28, 12, 28, 12), CornerRadius = new(24),
            Background = Ui.Brush(spectrum[0]), Foreground = Ui.Brush("#1B1430"),
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            FocusVisualPrimaryBrush = new SolidColorBrush(whiteColor), FocusVisualPrimaryThickness = new(2), FocusVisualMargin = new(-3),
            IsTabStop = false, IsHitTestVisible = false,
        };
        var clearWhite = global::Windows.UI.Color.FromArgb(0, whiteColor.R, whiteColor.G, whiteColor.B);
        var peakWhite = global::Windows.UI.Color.FromArgb(145, whiteColor.R, whiteColor.G, whiteColor.B);
        var exploreShimmerBrush = new LinearGradientBrush
        {
            StartPoint = new(0, 0), EndPoint = new(1, 0.36),
            GradientStops =
            {
                new GradientStop { Color = clearWhite, Offset = 0 },
                new GradientStop { Color = peakWhite, Offset = 0.15 },
                new GradientStop { Color = clearWhite, Offset = 0.3 },
            },
        };
        var exploreShimmer = new Border { CornerRadius = new(24), Background = exploreShimmerBrush, IsHitTestVisible = false, Opacity = 0 };
        exploreWrap.Children.Add(explore); exploreWrap.Children.Add(exploreShimmer);
        news.Children.Add(exploreWrap);

        var credit = new TextBlock { Text = L("colorfulIntro.credit"), FontSize = 12, Foreground = Ui.Brush("#A9A4B5"), HorizontalAlignment = HorizontalAlignment.Center, Opacity = 0 };
        news.Children.Add(credit);
        overlay.Children.Add(news);

        // 8-stripe diagonal curtain
        var wipe = new Grid { IsHitTestVisible = false, Margin = new(-360, -40, -360, -40), RenderTransformOrigin = new(0.5, 0.5), RenderTransform = new CompositeTransform { SkewX = -12 } };
        var stripes = new List<Rectangle>();
        string[] wipeColors = [spectrum[10], spectrum[9], spectrum[8], spectrum[6], spectrum[5], spectrum[3], spectrum[2], spectrum[0]];
        for (int i = 0; i < wipeColors.Length; i++)
        {
            wipe.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            var stripe = new Rectangle { Fill = Ui.Brush(wipeColors[i]), Margin = new(-0.5, 0, -0.5, 0), RenderTransformOrigin = new(0.5, 1), RenderTransform = new CompositeTransform { ScaleY = 0 } };
            Grid.SetColumn(stripe, i); wipe.Children.Add(stripe); stripes.Add(stripe);
        }
        overlay.Children.Add(wipe);

        // Reusable particle pool (max 16 simultaneous ellipses)
        const int ParticlePoolSize = 16;
        var particlesLayer = new Grid { IsHitTestVisible = false };
        var particles = new Ellipse[ParticlePoolSize];
        var particleBrushes = new SolidColorBrush[ParticlePoolSize];
        var particleTransforms = new CompositeTransform[ParticlePoolSize];
        for (int i = 0; i < ParticlePoolSize; i++)
        {
            double size = 4 + (i % 4) * 2;
            var brush = new SolidColorBrush(whiteColor);
            var transform = new CompositeTransform();
            var dot = new Ellipse
            {
                Width = size, Height = size, Fill = brush,
                HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
                RenderTransformOrigin = new(0.5, 0.5), RenderTransform = transform, IsHitTestVisible = false, Opacity = 0,
            };
            particles[i] = dot; particleBrushes[i] = brush; particleTransforms[i] = transform;
            particlesLayer.Children.Add(dot);
        }
        overlay.Children.Add(particlesLayer);

        // Touch/click-revealed top-right controls (Mute + Skip), hidden until interaction!
        bool audioMuted = reduced || force || model.Playing;
        var muteIcon = Glyph(audioMuted ? "\uE74F" : "\uE767", 15, new SolidColorBrush(whiteColor));
        var muteBtn = new Button
        {
            Content = muteIcon,
            MinWidth = 44, MinHeight = 44, CornerRadius = new(22), Padding = new(0),
            Background = Ui.Brush("#FFFFFF1A"), Foreground = new SolidColorBrush(whiteColor),
            FocusVisualPrimaryBrush = new SolidColorBrush(whiteColor), FocusVisualPrimaryThickness = new(2), FocusVisualMargin = new(-3),
            Visibility = reduced ? Visibility.Collapsed : Visibility.Visible,
        };
        AutomationProperties.SetName(muteBtn, L(audioMuted ? "colorfulIntro.unmute" : "colorfulIntro.mute"));

        var skip = new Button
        {
            Content = L("colorfulIntro.skip"),
            MinWidth = 44, MinHeight = 44, Background = Ui.Brush("#FFFFFF1A"), Foreground = new SolidColorBrush(whiteColor),
            CornerRadius = new(22), Padding = new(16, 8, 16, 8),
            FocusVisualPrimaryBrush = new SolidColorBrush(whiteColor), FocusVisualPrimaryThickness = new(2), FocusVisualMargin = new(-3),
        };
        var controlsBar = new StackPanel
        {
            Orientation = Orientation.Horizontal, Spacing = 8,
            HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
            Margin = new(24), Opacity = 0, IsHitTestVisible = false,
            Children = { muteBtn, skip },
        };
        overlay.Children.Add(controlsBar);

        // Optional 80 BPM soundtrack via MediaPlayer (native Media Foundation, independent of NAudio playback).
        global::Windows.Media.Playback.MediaPlayer? mediaPlayer = null;
        if (!reduced && !force)
        {
            string audioPath = System.IO.Path.Combine(AppContext.BaseDirectory, "Assets", "Audio", "colorful-intro.m4a");
            if (File.Exists(audioPath))
            {
                try
                {
                    mediaPlayer = new global::Windows.Media.Playback.MediaPlayer
                    {
                        Source = global::Windows.Media.Core.MediaSource.CreateFromUri(new Uri(audioPath)),
                        Volume = 0.85,
                        IsMuted = audioMuted,
                        AutoPlay = false,
                    };
                }
                catch { mediaPlayer = null; }
            }
        }

        var hideControlsTimer = DispatcherQueue.CreateTimer();
        hideControlsTimer.Interval = TimeSpan.FromSeconds(3.0);
        hideControlsTimer.IsRepeating = false;
        bool controlsVisible = false;
        bool finalStageInteractive = false;
        var clock = new System.Diagnostics.Stopwatch();

        void SetControlsVisible(bool visible)
        {
            controlsVisible = visible;
            controlsBar.Opacity = visible ? 1 : 0;
            controlsBar.IsHitTestVisible = visible;
            skip.IsTabStop = visible;
            muteBtn.IsTabStop = visible && !reduced;
        }
        SetControlsVisible(false);

        void RevealControls()
        {
            SetControlsVisible(true);
            hideControlsTimer.Stop();
            if (!finalStageInteractive) hideControlsTimer.Start();
        }
        hideControlsTimer.Tick += (_, _) =>
        {
            var focused = FocusManager.GetFocusedElement(overlay.XamlRoot);
            if (ReferenceEquals(focused, skip) || ReferenceEquals(focused, muteBtn) || finalStageInteractive) return;
            SetControlsVisible(false);
        };

        EventHandler<object>? rendering = null;
        bool closed = false;
        void StopClock() { if (rendering != null) { Microsoft.UI.Xaml.Media.CompositionTarget.Rendering -= rendering; rendering = null; } }
        void StopAudio()
        {
            if (mediaPlayer == null) return;
            try { mediaPlayer.Pause(); mediaPlayer.Dispose(); } catch { }
            mediaPlayer = null;
        }
        void Close()
        {
            if (closed) return;
            closed = true;
            hideControlsTimer.Stop();
            StopClock();
            StopAudio();
            root.Children.Remove(overlay);
            done.TrySetResult();
        }

        muteBtn.Click += (_, _) =>
        {
            audioMuted = !audioMuted;
            muteIcon.Glyph = audioMuted ? "\uE74F" : "\uE767";
            AutomationProperties.SetName(muteBtn, L(audioMuted ? "colorfulIntro.unmute" : "colorfulIntro.mute"));
            if (mediaPlayer != null)
            {
                mediaPlayer.IsMuted = audioMuted;
                if (audioMuted) mediaPlayer.Pause();
                else
                {
                    if (clock.IsRunning && clock.Elapsed.TotalSeconds < IntroEnd - 0.3)
                        mediaPlayer.PlaybackSession.Position = clock.Elapsed;
                    mediaPlayer.Play();
                }
            }
            RevealControls();
        };
        explore.Click += (_, _) => Close();
        skip.Click += (_, _) => Close();
        overlay.Tapped += (_, args) =>
        {
            if (args.OriginalSource is DependencyObject dep)
            {
                var cur = dep;
                while (cur != null)
                {
                    if (ReferenceEquals(cur, skip) || ReferenceEquals(cur, muteBtn) || ReferenceEquals(cur, explore)) return;
                    cur = VisualTreeHelper.GetParent(cur);
                }
            }
            RevealControls();
        };
        overlay.KeyDown += (_, args) =>
        {
            if (args.Key == global::Windows.System.VirtualKey.Escape)
            {
                args.Handled = true;
                Close();
                return;
            }
            if (args.Key == global::Windows.System.VirtualKey.Enter)
            {
                var focused = FocusManager.GetFocusedElement(overlay.XamlRoot);
                if (ReferenceEquals(focused, muteBtn)) return;
                args.Handled = true;
                Close();
                return;
            }
            if (args.Key == global::Windows.System.VirtualKey.Tab)
            {
                args.Handled = true;
                if (!controlsVisible && !finalStageInteractive) RevealControls();
                var list = new List<Button>();
                if (controlsVisible)
                {
                    if (!reduced) list.Add(muteBtn);
                    list.Add(skip);
                }
                if (finalStageInteractive) list.Add(explore);
                if (list.Count == 0) return;
                bool shift = InputKeyboardSource.GetKeyStateForCurrentThread(global::Windows.System.VirtualKey.Shift).HasFlag(global::Windows.UI.Core.CoreVirtualKeyStates.Down);
                var focused = FocusManager.GetFocusedElement(overlay.XamlRoot) as Button;
                int idx = focused != null ? list.IndexOf(focused) : -1;
                int nextIdx = idx < 0 ? 0 : (idx + (shift ? -1 : 1) + list.Count) % list.Count;
                list[nextIdx].Focus(FocusState.Keyboard);
            }
        };

        // --- Easing & single-clock helpers --------------------------------------------------------------------------
        static double Power2In(double p) => p * p;
        static double Power2Out(double p) => 1 - (1 - p) * (1 - p);
        static double Power2InOut(double p) => p < 0.5 ? 2 * p * p : 1 - Math.Pow(-2 * p + 2, 2) / 2;
        static double Power3In(double p) => p * p * p;
        static double Power3Out(double p) => 1 - Math.Pow(1 - p, 3);
        static double Power4Out(double p) => 1 - Math.Pow(1 - p, 4);
        static double ExpoOut(double p) => p >= 1 ? 1 : 1 - Math.Pow(2, -10 * p);
        static double SineInOut(double p) => -(Math.Cos(Math.PI * p) - 1) / 2;
        static Func<double, double> BackOut(double s) => p => { double q = p - 1; return 1 + (s + 1) * q * q * q + s * q * q; };

        var tracks = new Dictionary<(FrameworkElement Element, string Property), List<(double Start, double Duration, double From, double To, Func<double, double> Ease)>>();
        void Tween(FrameworkElement element, string property, double from, double to, double start, double duration, Func<double, double> ease)
        {
            if (!tracks.TryGetValue((element, property), out var list)) tracks[(element, property)] = list = [];
            list.Add((start, duration, from, to, ease));
            list.Sort((x, y) => x.Start.CompareTo(y.Start));
        }
        static double ValueAt(List<(double Start, double Duration, double From, double To, Func<double, double> Ease)> segments, double t)
        {
            if (t < segments[0].Start) return segments[0].From;
            var segment = segments[0];
            for (int i = segments.Count - 1; i >= 0; i--)
                if (segments[i].Start <= t) { segment = segments[i]; break; }
            double p = segment.Duration <= 0 ? 1 : Math.Clamp((t - segment.Start) / segment.Duration, 0, 1);
            return segment.From + (segment.To - segment.From) * segment.Ease(p);
        }
        static CompositeTransform TransformOf(FrameworkElement element)
        {
            if (element.RenderTransform is CompositeTransform existing) return existing;
            element.RenderTransformOrigin = new(0.5, 0.5);
            var created = new CompositeTransform();
            element.RenderTransform = created;
            return created;
        }

        string activeStyleApplied = "";
        void ApplyStyleGeometry(string styleId)
        {
            if (activeStyleApplied == styleId) return;
            activeStyleApplied = styleId;
            bool isClay = styleId == "clay";
            bool isMinimal = styleId == "minimal";

            desktopFrame.CornerRadius = new(isMinimal ? 12 : 22);
            desktopShellGrid.Padding = isClay ? new(10) : new(0);
            desktopShellGrid.ColumnSpacing = isClay ? 10 : 0;
            desktopAmbient.Opacity = isMinimal ? 0 : isClay ? 0.14 : 1.0;

            sidebar.CornerRadius = new(isClay ? 24 : 0);
            sidebar.BorderThickness = isClay ? new(1) : new(0, 0, 1, 0);
            sidebar.Padding = new(12, 12, 12, isMinimal ? 62 : 10);

            activeNavPill.CornerRadius = new(isClay ? 15 : isMinimal ? 4 : 10);
            activeNavBar.Width = isMinimal ? 2 : 3;
            activeNavBar.CornerRadius = new(isMinimal ? 0 : 2);

            topBar.CornerRadius = new(isClay ? 22 : 0);
            topBar.BorderThickness = isClay ? new(1) : new(0, 0, 0, 1);
            topBar.Background = isClay ? bSurface : new SolidColorBrush(global::Windows.UI.Color.FromArgb(0, 0, 0, 0));

            searchBox.CornerRadius = new(isMinimal ? 6 : 16);
            importBtn.CornerRadius = new(isMinimal ? 6 : 15);
            gearBtn.CornerRadius = new(isMinimal ? 6 : 15);
            createBtn.CornerRadius = new(isMinimal ? 6 : 13);
            importBtn.Background = isMinimal ? new SolidColorBrush(global::Windows.UI.Color.FromArgb(0, 0, 0, 0)) : bRaised;
            gearBtn.Background = isMinimal ? new SolidColorBrush(global::Windows.UI.Color.FromArgb(0, 0, 0, 0)) : bRaised;
            createBtn.Background = isMinimal ? new SolidColorBrush(global::Windows.UI.Color.FromArgb(0, 0, 0, 0)) : bRaised;

            var tileRadius = new CornerRadius(isClay ? 10 : isMinimal ? 5 : 7);
            favTile.CornerRadius = tileRadius;
            colTile1.CornerRadius = tileRadius;
            colTile3.CornerRadius = tileRadius;
            colTile1.Background = isMinimal ? new SolidColorBrush(global::Windows.UI.Color.FromArgb(0, 0, 0, 0)) : bTile;
            colTile3.Background = isMinimal ? new SolidColorBrush(global::Windows.UI.Color.FromArgb(0, 0, 0, 0)) : bTile;

            foreach (var fc in featuredCards) fc.CornerRadius = new(isClay ? 18 : isMinimal ? 6 : 11);
            if (featuredPlayBadge != null) featuredPlayBadge.CornerRadius = new(isMinimal ? 6 : 13);
            foreach (var rc in relCards)
            {
                rc.CornerRadius = new(isClay ? 14 : isMinimal ? 6 : 9);
                rc.Background = isMinimal ? new SolidColorBrush(global::Windows.UI.Color.FromArgb(0, 0, 0, 0)) : bSurface;
            }

            if (isMinimal)
            {
                playerBar.Width = double.NaN;
                playerBar.HorizontalAlignment = HorizontalAlignment.Stretch;
                playerBar.Margin = new(0);
                playerBar.CornerRadius = new(0);
                playerBar.BorderThickness = new(0, 1, 0, 0);
                playerBar.Height = 54;
                playBtn.CornerRadius = new(6);
            }
            else
            {
                playerBar.Width = 430;
                playerBar.HorizontalAlignment = HorizontalAlignment.Center;
                playerBar.Margin = new(200, 0, 0, 12);
                playerBar.CornerRadius = new(isClay ? 26 : 26);
                playerBar.BorderThickness = new(1);
                playerBar.Height = 52;
                playBtn.CornerRadius = new(16);
            }

            foreach (var (sid, pair) in hudPills)
            {
                bool active = sid == styleId;
                pair.Pill.Background = active ? bAccent : new SolidColorBrush(global::Windows.UI.Color.FromArgb(0, 0, 0, 0));
                pair.Label.Foreground = active ? bOnAccent : Ui.Brush("#F4F0FB8C");
            }
        }

        void ApplyShowcaseAt(double t)
        {
            int idx = 0;
            for (int i = 0; i < showcaseEvents.Count; i++)
                if (showcaseEvents[i].At <= t) idx = i;
            var cur = showcaseEvents[idx];
            var prev = idx > 0 ? showcaseEvents[idx - 1] : cur;
            double p = idx == 0 ? 1 : IntroFade(cur.At, t);
            var a = prev.Palette;
            var b = cur.Palette;

            ApplyStyleGeometry(b.StyleId);
            if (hudSubText.Text != b.Subtitle) hudSubText.Text = b.Subtitle;
            if (hudColorText.Text != b.ColorName) hudColorText.Text = b.ColorName;

            bool isClay = b.StyleId == "clay";
            bool isMinimal = b.StyleId == "minimal";
            var bg = IntroMix(a.Bg, b.Bg, p);
            var surface = IntroMix(a.Surface, b.Surface, p);
            var raised = IntroMix(a.Raised, b.Raised, p);
            var sidebarC = IntroMix(a.Sidebar, b.Sidebar, p);
            var playerC = IntroMix(a.Player, b.Player, p);
            var tileC = IntroMix(a.Tile, b.Tile, p);
            var textC = IntroMix(a.Text, b.Text, p);
            var textStrongC = IntroMix(a.TextStrong, b.TextStrong, p);
            var textMutedC = IntroMix(a.TextMuted, b.TextMuted, p);
            var accentC = IntroMix(a.Accent, b.Accent, p);
            var onAccentC = IntroMix(a.OnAccent, b.OnAccent, p);
            var lineC = IntroMix(a.Line, b.Line, p);
            var borderC = IntroMix(a.Border, b.Border, p);
            var wellC = IntroMix(a.Well, b.Well, p);
            var clayBoundC = IntroMix(a.ClayBoundary, b.ClayBoundary, p);
            var pebbleC = IntroMix(a.Pebble, b.Pebble, p);

            bBg.Color = bg;
            bSurface.Color = surface;
            bRaised.Color = raised;
            bSidebar.Color = isClay ? surface : isMinimal ? bg : sidebarC;
            bPlayer.Color = isClay ? surface : isMinimal ? surface : playerC;
            bTile.Color = tileC;
            bText.Color = textC;
            bTextStrong.Color = textStrongC;
            bTextMuted.Color = textMutedC;
            bAccent.Color = accentC;
            bOnAccent.Color = onAccentC;
            bLine.Color = lineC;
            bBorder.Color = isClay ? clayBoundC : borderC;

            bActiveNavBg.Color = isClay ? wellC : isMinimal ? global::Windows.UI.Color.FromArgb(0, 0, 0, 0) : raised;
            bActiveNavBorder.Color = isClay ? clayBoundC : global::Windows.UI.Color.FromArgb(0, 0, 0, 0);
            activeNavText.Foreground = isMinimal ? bAccent : bTextStrong;
            bSearchBg.Color = isClay ? wellC : isMinimal ? global::Windows.UI.Color.FromArgb(0, 0, 0, 0) : surface;
            bSearchBorder.Color = isClay ? clayBoundC : borderC;
            bFavBg.Color = isMinimal ? global::Windows.UI.Color.FromArgb(0, 0, 0, 0) : accentC;
            bFavFg.Color = isMinimal ? accentC : onAccentC;
            bFavBorder.Color = isMinimal ? accentC : global::Windows.UI.Color.FromArgb(0, 0, 0, 0);
            bPlayBg.Color = isClay ? pebbleC : accentC;

            bAmbientBrush.GradientStops[0].Color = global::Windows.UI.Color.FromArgb(52, accentC.R, accentC.G, accentC.B);
            bAmbientBrush.GradientStops[1].Color = global::Windows.UI.Color.FromArgb(0, accentC.R, accentC.G, accentC.B);
            bAuraBrush.GradientStops[0].Color = global::Windows.UI.Color.FromArgb(80, accentC.R, accentC.G, accentC.B);
            bAuraBrush.GradientStops[1].Color = global::Windows.UI.Color.FromArgb(0, accentC.R, accentC.G, accentC.B);

            double progressRatio = Math.Clamp(0.28 + Math.Max(0, t - 4.6) * 0.042, 0.28, 0.88);
            playerProgressFill.Width = 220 * progressRatio;
        }

        // Feature card colour tracks
        var newsTracks = newsCards.Select((_, i) =>
        {
            var baseCol = Ui.Brush(spectrum[(i * 4 + 1) % spectrum.Length]).Color;
            var track = new IntroColorTrack(baseCol);
            track.Add(IntroFeatureSteps[0], Ui.Brush(spectrum[(i * 4 + 3) % spectrum.Length]).Color);
            track.Add(IntroFeatureSteps[1], baseCol);
            return track;
        }).ToArray();

        // Ignition particles (12 hue-ordered spectrum dots)
        var ignitionSpecs = new (double Angle, global::Windows.UI.Color Color, double Delay)[12];
        for (int i = 0; i < 12; i++)
            ignitionSpecs[i] = (i * Math.PI * 2 / 12.0, Ui.Brush(spectrum[i % spectrum.Length]).Color, i * 0.02);

        // CTA burst particles (16)
        var burstSpecs = new (double Angle, double Distance, global::Windows.UI.Color Color)[16];
        for (int i = 0; i < 16; i++)
            burstSpecs[i] = (i * Math.PI * 2 / 16.0 + (i % 2 == 0 ? 0.08 : -0.06), 62 + ((i * 23) % 58), Ui.Brush(spectrum[i % spectrum.Length]).Color);

        void ApplyParticles(double t, double stageW, double stageH)
        {
            double vmin = Math.Min(stageW, stageH);
            double orbitRadius = vmin * 0.22;
            for (int i = 0; i < ParticlePoolSize; i++) particles[i].Opacity = 0;

            if (t >= 0 && t < 1.06)
            {
                for (int i = 0; i < 12; i++)
                {
                    var spec = ignitionSpecs[i];
                    if (t < spec.Delay) continue;
                    double expandP = Math.Clamp((t - spec.Delay) / 0.38, 0, 1);
                    double radius = orbitRadius * ExpoOut(expandP);
                    double spin = t < 0.38 ? 0 : (120.0 * Math.PI / 180.0) * Power2InOut(Math.Clamp((t - 0.38) / 0.62, 0, 1));
                    double scale = 1.0;
                    double opacity = Math.Clamp(expandP * 3, 0, 1);
                    if (t >= 0.58)
                    {
                        double convergeP = Math.Clamp((t - 0.58) / 0.42, 0, 1);
                        double e = Power3In(convergeP);
                        radius *= 1 - e;
                        scale = 1 - 0.6 * e;
                        if (t > 0.94) opacity = 1 - Math.Clamp((t - 0.94) / 0.12, 0, 1);
                    }
                    double angle = spec.Angle + spin;
                    particleBrushes[i].Color = spec.Color;
                    particleTransforms[i].TranslateX = Math.Cos(angle) * radius;
                    particleTransforms[i].TranslateY = Math.Sin(angle) * radius;
                    particleTransforms[i].ScaleX = scale;
                    particleTransforms[i].ScaleY = scale;
                    particles[i].Opacity = opacity;
                }
            }
            else if (t >= 3.05 && t < 3.95)
            {
                double letterSpacing = 54;
                double halfSpan = (letters.Count - 1) * letterSpacing / 2.0;
                for (int i = 0; i < letters.Count; i++)
                {
                    double start = 3.05 + i * 0.04;
                    if (t < start || t > start + 0.48) continue;
                    double p = (t - start) / 0.48;
                    double ease = Power2Out(p);
                    double baseX = i * letterSpacing - halfSpan;
                    for (int k = 0; k < 2; k++)
                    {
                        int slot = i * 2 + k;
                        if (slot >= ParticlePoolSize) break;
                        double dir = k == 0 ? -1 : 1;
                        particleBrushes[slot].Color = letters[i].TargetColor;
                        particleTransforms[slot].TranslateX = baseX + dir * (4 + 16 * ease);
                        particleTransforms[slot].TranslateY = -12 - 36 * ease;
                        particleTransforms[slot].ScaleX = 1 - 0.5 * p;
                        particleTransforms[slot].ScaleY = 1 - 0.5 * p;
                        particles[slot].Opacity = 1 - p;
                    }
                }
            }
            else if (t >= IntroCtaBurst && t < IntroCtaBurst + 0.72)
            {
                double p = Math.Clamp((t - IntroCtaBurst) / 0.68, 0, 1);
                double ease = ExpoOut(p);
                double ctaY = 148;
                for (int i = 0; i < 16; i++)
                {
                    var spec = burstSpecs[i];
                    particleBrushes[i].Color = spec.Color;
                    particleTransforms[i].TranslateX = Math.Cos(spec.Angle) * spec.Distance * ease;
                    particleTransforms[i].TranslateY = ctaY + Math.Sin(spec.Angle) * spec.Distance * ease;
                    particleTransforms[i].ScaleX = 1 - 0.45 * p;
                    particleTransforms[i].ScaleY = 1 - 0.45 * p;
                    particles[i].Opacity = 1 - p;
                }
            }
        }

        void Apply(double t)
        {
            double stageW = overlay.ActualWidth > 0 ? overlay.ActualWidth : 1200;
            double stageH = overlay.ActualHeight > 0 ? overlay.ActualHeight : 760;

            foreach (var ((el, prop), segs) in tracks)
            {
                double v = ValueAt(segs, t);
                switch (prop)
                {
                    case "Opacity": el.Opacity = v; break;
                    case "X": TransformOf(el).TranslateX = v; break;
                    case "Y": TransformOf(el).TranslateY = v; break;
                    case "Scale": var tr = TransformOf(el); tr.ScaleX = v; tr.ScaleY = v; break;
                    case "ScaleY": TransformOf(el).ScaleY = v; break;
                    case "Rotation": TransformOf(el).Rotation = v; break;
                    case "RotX": if (el.Projection is PlaneProjection px) px.RotationX = v; break;
                    case "RotY": if (el.Projection is PlaneProjection py) py.RotationY = v; break;
                }
            }

            // Ambient blob drift loop
            if (t >= 2.0)
            {
                double driftT = t - 2.0;
                for (int i = 0; i < blobElements.Count; i++)
                {
                    var spec = blobSpecs[i];
                    double wave = Math.Sin(driftT * Math.PI * 2 / spec.Period);
                    var tr = TransformOf(blobElements[i]);
                    tr.TranslateX = spec.SignX * stageW * 0.055 * wave;
                    tr.TranslateY = spec.SignY * stageH * 0.055 * wave;
                    tr.Rotation = spec.SignX * 7.5 * wave;
                }
            }

            // Title diagonal shimmer (2.62 - 3.18)
            for (int i = 0; i < letters.Count; i++)
            {
                var l = letters[i];
                double ls = 2.62 + i * 0.035;
                if (t >= ls && t <= ls + 0.28)
                {
                    double p = (t - ls) / 0.28;
                    double center = -0.25 + 1.5 * p;
                    l.ShimmerBrush.GradientStops[1].Offset = Math.Clamp(center - 0.16, 0, 1);
                    l.ShimmerBrush.GradientStops[2].Offset = Math.Clamp(center, 0, 1);
                    l.ShimmerBrush.GradientStops[3].Offset = Math.Clamp(center + 0.16, 0, 1);
                    l.PeakStop.Color = IntroMix(baseInkColor, whiteColor, 0.85 * Math.Sin(p * Math.PI));
                }
                else
                {
                    l.PeakStop.Color = baseInkColor;
                }
            }

            // Curtain origin swap at 4.45
            var curtainOrigin = t < IntroCurtainSwap ? new global::Windows.Foundation.Point(0.5, 1) : new global::Windows.Foundation.Point(0.5, 0);
            foreach (var stripe in stripes) stripe.RenderTransformOrigin = curtainOrigin;

            // Faithful Desktop Openfy Showcase colours & style morph
            if (t >= IntroShowIn - 0.1 && t <= IntroShowExit + 0.6)
            {
                ApplyShowcaseAt(t);
            }

            // Morph sheen sweep across desktop frame at 7.92 and 10.92
            double morphOpacity = 0;
            foreach (double ms in new[] { 7.92, 10.92 })
            {
                if (t >= ms && t <= ms + 0.44)
                {
                    double p = (t - ms) / 0.44;
                    double center = -0.3 + 1.6 * p;
                    morphSheenBrush.GradientStops[0].Offset = Math.Clamp(center - 0.16, 0, 1);
                    morphSheenBrush.GradientStops[1].Offset = Math.Clamp(center, 0, 1);
                    morphSheenBrush.GradientStops[2].Offset = Math.Clamp(center + 0.16, 0, 1);
                    morphOpacity = Math.Sin(p * Math.PI);
                }
            }
            morphSheen.Opacity = morphOpacity;

            // News card colour pulse
            for (int i = 0; i < newsCards.Count; i++)
            {
                var c = newsTracks[i].At(t);
                if (newsCards[i].Dot.Background is SolidColorBrush dotBrush) dotBrush.Color = c;
                if (newsCards[i].AccentBar.Background is SolidColorBrush barBrush) barBrush.Color = c;
            }

            // CTA looping diagonal shimmer (every 2.4 s from 16.55)
            if (t >= IntroCtaSheen)
            {
                double cycle = (t - IntroCtaSheen) % 2.4;
                if (cycle < 0.68)
                {
                    double p = cycle / 0.68;
                    double center = -0.3 + 1.6 * p;
                    exploreShimmerBrush.GradientStops[0].Offset = Math.Clamp(center - 0.16, 0, 1);
                    exploreShimmerBrush.GradientStops[1].Offset = Math.Clamp(center, 0, 1);
                    exploreShimmerBrush.GradientStops[2].Offset = Math.Clamp(center + 0.16, 0, 1);
                    exploreShimmer.Opacity = 1;
                }
                else exploreShimmer.Opacity = 0;
            }

            ApplyParticles(t, stageW, stageH);

            if (!finalStageInteractive && t >= IntroInteractive)
            {
                finalStageInteractive = true;
                explore.IsTabStop = true;
                explore.IsHitTestVisible = true;
                hideControlsTimer.Stop();
            }
        }

        void SetFinalFrame()
        {
            foreach (var blob in blobElements) blob.Opacity = 0.48;
            ignitionDot.Opacity = 0; logoHalo.Opacity = 0; ring1.Opacity = 0; ring2.Opacity = 0;
            logo.Opacity = 0; kicker.Opacity = 0; title.Opacity = 0; subtitle.Opacity = 0;
            showcaseHost.Opacity = 0;
            foreach (var p in particles) p.Opacity = 0;
            foreach (var stripe in stripes) TransformOf(stripe).ScaleY = 0;
            foreach (var (card, dot, accentBar) in newsCards)
            {
                card.Opacity = 1; dot.Opacity = 1;
                TransformOf(dot).ScaleX = 1; TransformOf(dot).ScaleY = 1;
                TransformOf(accentBar).ScaleY = 1;
            }
            exploreWrap.Opacity = 1; exploreShimmer.Opacity = 0; credit.Opacity = 1;
            finalStageInteractive = true;
            explore.IsTabStop = true; explore.IsHitTestVisible = true;
        }

        bool settledMain = false;
        rendering = (_, _) =>
        {
            if (closed) return;
            double t = clock.Elapsed.TotalSeconds;
            if (!settledMain && t >= IntroEnd)
            {
                settledMain = true;
                Apply(IntroEnd);
            }
            Apply(t);
        };

        overlay.Loaded += (_, _) =>
        {
            if (closed) return;
            if (reduced)
            {
                SetFinalFrame();
                explore.Focus(FocusState.Programmatic);
                return;
            }

            double stageH = overlay.ActualHeight > 0 ? overlay.ActualHeight : 760;

            // Opening (0.00 - 4.00 s)
            Tween(ignitionDot, "Opacity", 0, 1, 0.00, 0.25, Power4Out);
            Tween(ignitionDot, "Scale", 0, 1, 0.00, 0.32, Power4Out);
            Tween(ignitionDot, "Opacity", 1, 0, 0.94, 0.12, Power2In);

            Tween(logo, "Opacity", 0, 1, 0.98, 0.10, Power2Out);
            Tween(logo, "Scale", 0, 1, 0.98, 0.52, BackOut(2.2));
            Tween(logo, "Rotation", -120, 0, 0.98, 0.52, BackOut(2.2));
            Tween(logo, "Scale", 1, 0.4, 1.55, 0.48, Power2InOut);
            Tween(logo, "Y", 0, -stageH * 0.28, 1.55, 0.48, Power2InOut);
            Tween(logo, "Opacity", 1, 0, IntroCurtainSwap, 0.01, Power2In);

            Tween(ring1, "Scale", 0.3, 3.1, 0.98, 0.54, ExpoOut);
            Tween(ring1, "Opacity", 0.9, 0, 0.98, 0.54, ExpoOut);
            Tween(ring2, "Scale", 0.3, 3.1, 1.07, 0.54, ExpoOut);
            Tween(ring2, "Opacity", 0.9, 0, 1.07, 0.54, ExpoOut);
            Tween(logoHalo, "Opacity", 0, 0.8, 0.98, 0.22, Power2Out);
            Tween(logoHalo, "Opacity", 0.8, 0, 1.20, 0.38, Power2InOut);

            for (int i = 0; i < blobElements.Count; i++)
                Tween(blobElements[i], "Opacity", 0, 0.52, 0.95 + i * 0.08, 1.0, Power3Out);

            double letterCenter = (letters.Count - 1) / 2.0;
            for (int i = 0; i < letters.Count; i++)
            {
                var l = letters[i];
                double start = 1.75 + Math.Abs(i - letterCenter) * 0.036;
                double signY = (i % 2 == 0) ? 1 : -1;
                double scatterX = (i - letterCenter) * 16;
                double scatterY = signY * 110;
                double scatterRotY = (i - letterCenter) * 10;
                Tween(l.Box, "X", scatterX, 0, start, 0.76, BackOut(1.6));
                Tween(l.Box, "Y", scatterY, 0, start, 0.76, BackOut(1.6));
                Tween(l.Box, "Scale", 0.6, 1, start, 0.76, BackOut(1.6));
                Tween(l.Box, "RotX", -100, 0, start, 0.76, BackOut(1.6));
                Tween(l.Box, "RotY", scatterRotY, 0, start, 0.76, BackOut(1.6));
                Tween(l.Box, "Opacity", 0, 1, start, 0.38, Power3Out);

                double waveStart = 3.05 + i * 0.04;
                Tween(l.Paint, "Opacity", 0, 1, waveStart, 0.40, Power2Out);
                Tween(l.Base, "Opacity", 1, 0, waveStart, 0.40, Power2Out);
                Tween(l.Box, "Y", 0, -16, waveStart, 0.18, SineInOut);
                Tween(l.Box, "Y", -16, 0, waveStart + 0.18, 0.18, SineInOut);
                Tween(l.Box, "Scale", 1, 1.12, waveStart, 0.18, SineInOut);
                Tween(l.Box, "Scale", 1.12, 1, waveStart + 0.18, 0.18, SineInOut);
            }
            Tween(kicker, "Y", 12, 0, 2.20, 0.38, Power3Out);
            Tween(kicker, "Opacity", 0, 0.85, 2.20, 0.38, Power3Out);
            Tween(subtitle, "Y", 10, 0, 2.30, 0.40, Power3Out);
            Tween(subtitle, "Opacity", 0, 0.88, 2.30, 0.40, Power3Out);
            Tween(kicker, "Opacity", 0.85, 0, IntroCurtainSwap, 0.01, Power2In);
            Tween(subtitle, "Opacity", 0.88, 0, IntroCurtainSwap, 0.01, Power2In);
            Tween(title, "Opacity", 1, 0, IntroCurtainSwap, 0.01, Power2In);

            // 8-stripe diagonal curtain (4.05 - 4.85)
            double stripeCenter = (stripes.Count - 1) / 2.0;
            for (int i = 0; i < stripes.Count; i++)
            {
                double stagger = Math.Abs(i - stripeCenter) * 0.032;
                Tween(stripes[i], "ScaleY", 0, 1, IntroCurtain + stagger, 0.32, Power3In);
                Tween(stripes[i], "ScaleY", 1, 0, IntroCurtainSwap + stagger, 0.34, Power3Out);
            }

            // Faithful Openfy Desktop Showcase (4.55 - 14.55)
            Tween(showcaseHost, "Opacity", 0, 1, IntroShowIn, 0.42, Power3Out);
            Tween(showcaseHost, "Y", 32, 0, IntroShowIn, 0.52, BackOut(1.25));
            Tween(showcaseHost, "Scale", 0.93, 1, IntroShowIn, 0.52, BackOut(1.25));

            for (int i = 1; i < showcaseEvents.Count; i++)
                Tween(hudColorChip, "Scale", 1.09, 1, showcaseEvents[i].At, 0.30, Power2Out);

            foreach (double morphAt in new[] { 7.88, 10.88 })
            {
                Tween(deviceWrap, "Scale", 1, 0.964, morphAt, 0.12, Power2In);
                Tween(deviceWrap, "Scale", 0.964, 1, morphAt + 0.12, 0.36, BackOut(1.8));
            }

            Tween(showcaseHost, "Opacity", 1, 0, IntroShowExit, 0.45, Power2In);
            Tween(showcaseHost, "Y", 0, -38, IntroShowExit, 0.45, Power2In);
            Tween(showcaseHost, "Scale", 1, 0.94, IntroShowExit, 0.45, Power2In);

            // Novedades cards + CTA + credit (14.68 - 18.00)
            for (int i = 0; i < newsCards.Count; i++)
            {
                var (card, dot, accentBar) = newsCards[i];
                double start = IntroFeatures + i * 0.12;
                Tween(card, "X", -36, 0, start, 0.42, Power3Out);
                Tween(card, "Opacity", 0, 1, start, 0.42, Power3Out);
                Tween(dot, "Opacity", 0, 1, start + 0.10, 0.10, Power2Out);
                Tween(dot, "Scale", 0, 1, start + 0.10, 0.42, BackOut(3.0));
                Tween(accentBar, "ScaleY", 0, 1, start + 0.04, 0.42, Power3Out);
                foreach (double at in IntroFeatureSteps)
                    Tween(dot, "Scale", 1.24, 1, at, 0.34, Power2Out);
            }

            Tween(exploreWrap, "Y", 18, 0, IntroCta, 0.44, BackOut(2.0));
            Tween(exploreWrap, "Scale", 0.9, 1, IntroCta, 0.44, BackOut(2.0));
            Tween(exploreWrap, "Opacity", 0, 1, IntroCta, 0.30, Power3Out);
            Tween(credit, "Y", 8, 0, IntroCredit, 0.40, Power3Out);
            Tween(credit, "Opacity", 0, 1, IntroCredit, 0.40, Power3Out);

            ApplyShowcaseAt(0);
            Apply(0);
            clock.Start();
            if (mediaPlayer != null && !audioMuted)
            {
                try { mediaPlayer.Play(); } catch { }
            }
            Microsoft.UI.Xaml.Media.CompositionTarget.Rendering += rendering;
            overlay.Focus(FocusState.Programmatic);
        };

        root.Children.Add(overlay);
        return done.Task;
    }

    // --- 18 s schedule (strict 80 BPM grid: 0.75 s per beat), shared with Web and Android -----------------------
    private const double IntroCurtain = 4.05;
    private const double IntroCurtainSwap = 4.45;
    private const double IntroShowIn = 4.55;
    private const double IntroShowStart = 5.00;
    private const double IntroBeat = 0.75;
    private const double IntroShowExit = 14.00;
    private const double IntroFeatures = 14.68;
    private static readonly double[] IntroFeatureSteps = [15.40, 16.20];
    private const double IntroCta = 15.55;
    private const double IntroCtaBurst = 15.95;
    private const double IntroCtaSheen = 16.55;
    private const double IntroCredit = 16.35;
    private const double IntroInteractive = 16.90;
    private const double IntroEnd = 18.00;
    private const double IntroColorFade = 0.30;

    private static double IntroFade(double at, double t) => -(Math.Cos(Math.PI * Math.Clamp((t - at) / IntroColorFade, 0, 1)) - 1) / 2;

    private static global::Windows.UI.Color IntroMix(global::Windows.UI.Color a, global::Windows.UI.Color b, double p)
    {
        static byte Lerp(byte x, byte y, double q) => (byte)Math.Round(x + (y - x) * q);
        return global::Windows.UI.Color.FromArgb(Lerp(a.A, b.A, p), Lerp(a.R, b.R, p), Lerp(a.G, b.G, p), Lerp(a.B, b.B, p));
    }

    private sealed class IntroColorTrack(global::Windows.UI.Color baseColor)
    {
        private readonly List<(double At, global::Windows.UI.Color Color)> events = [];
        public global::Windows.UI.Color Base { get; } = baseColor;
        public void Add(double at, global::Windows.UI.Color color) { events.Add((at, color)); events.Sort((x, y) => x.At.CompareTo(y.At)); }
        public global::Windows.UI.Color At(double t)
        {
            int current = -1;
            for (int i = 0; i < events.Count; i++) if (events[i].At <= t) current = i;
            if (current < 0) return Base;
            var from = current > 0 ? events[current - 1].Color : Base;
            return IntroMix(from, events[current].Color, IntroFade(events[current].At, t));
        }
    }

    private sealed record IntroShowcasePalette(
        string StyleId,
        string ColorName,
        string Subtitle,
        global::Windows.UI.Color Bg,
        global::Windows.UI.Color Surface,
        global::Windows.UI.Color Raised,
        global::Windows.UI.Color Sidebar,
        global::Windows.UI.Color Player,
        global::Windows.UI.Color Tile,
        global::Windows.UI.Color Text,
        global::Windows.UI.Color TextStrong,
        global::Windows.UI.Color TextMuted,
        global::Windows.UI.Color Accent,
        global::Windows.UI.Color OnAccent,
        global::Windows.UI.Color Line,
        global::Windows.UI.Color Border,
        global::Windows.UI.Color Well,
        global::Windows.UI.Color ClayBoundary,
        global::Windows.UI.Color Pebble);

    /// <summary>
    /// --intro-check &lt;dir&gt;: plays the Colorful intro (even with reduced motion) and renders frames in memory at fixed times
    /// with RenderTargetBitmap, so QA never needs screen captures. Writes intro-check.json with each frame's size.
    /// </summary>
    public async Task IntroCheckAsync(string directory)
    {
        Directory.CreateDirectory(directory);
        var release = ReleaseNotes.Bundled.FirstOrDefault(r => r.Intro == "colorful") ?? throw new InvalidOperationException("No hay una versión con intro colorful.");
        var frames = new Dictionary<string, object>();
        var playing = PlayColorfulIntroAsync(release, force: true);
        var clock = System.Diagnostics.Stopwatch.StartNew();
        foreach (double at in new[] { 1.2, 2.8, 3.6, 4.4, 5.4, 6.2, 8.5, 9.8, 11.5, 13.6, 15.2, 16.2, 17.5 })
        {
            var wait = TimeSpan.FromSeconds(at) - clock.Elapsed;
            if (wait > TimeSpan.Zero) await Task.Delay(wait);
            var bitmap = new Microsoft.UI.Xaml.Media.Imaging.RenderTargetBitmap();
            await bitmap.RenderAsync(root);
            var pixels = (await bitmap.GetPixelsAsync()).ToArray();
            string name = $"intro-{at:0.0}s".Replace(',', '.');
            var folder = await global::Windows.Storage.StorageFolder.GetFolderFromPathAsync(directory);
            var file = await folder.CreateFileAsync(name + ".png", global::Windows.Storage.CreationCollisionOption.ReplaceExisting);
            using (var stream = await file.OpenAsync(global::Windows.Storage.FileAccessMode.ReadWrite))
            {
                var encoder = await global::Windows.Graphics.Imaging.BitmapEncoder.CreateAsync(global::Windows.Graphics.Imaging.BitmapEncoder.PngEncoderId, stream);
                encoder.SetPixelData(global::Windows.Graphics.Imaging.BitmapPixelFormat.Bgra8, global::Windows.Graphics.Imaging.BitmapAlphaMode.Premultiplied, (uint)bitmap.PixelWidth, (uint)bitmap.PixelHeight, 96, 96, pixels);
                await encoder.FlushAsync();
            }
            frames[name] = new { width = bitmap.PixelWidth, height = bitmap.PixelHeight, elapsed = clock.Elapsed.TotalSeconds };
        }
        bool finished = playing.IsCompleted;
        await File.WriteAllTextAsync(System.IO.Path.Combine(directory, "intro-check.json"), System.Text.Json.JsonSerializer.Serialize(new { passed = true, closedBeforeEnd = finished, frames }, Contracts.Json));
    }
}
