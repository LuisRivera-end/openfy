using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using global::Windows.Graphics.Imaging;
using global::Windows.Storage.Streams;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    // Social's local Node session and the web shell share the contrast calculation.
    private static ClayTint ProfileClayTint(Dictionary<string, string> theme)
    {
        if (!theme.ContainsKey("--of-clay-slab")) return ClayTint.From(theme["--of-top"]);
        string Color(string key) => theme["--of-clay-" + key];
        return new(Color("slab"), Color("surface"), Color("raised"), Color("well"), Color("boundary"),
            Color("text"), Color("textMuted"), Color("accent"), Color("onAccent"),
            Color("dropContact"), Color("dropAmbient"), Color("highlight"), Color("shade"));
    }

    // Each surface owns its brushes. Opening the account card over another person's profile
    // must never recolour that profile, an artist page, or the app's global theme.
    private sealed class ProfileBrushes
    {
        internal readonly SolidColorBrush Top = Ui.Brush(Ui.P.Surface), Deep = Ui.Brush(Ui.P.Bg);
        internal readonly SolidColorBrush Text = Ui.Brush(Ui.P.Text), Muted = Ui.Brush(Ui.P.TextMuted);
        internal readonly SolidColorBrush Lift = Ui.Brush(Ui.P.Raised), Hairline = Ui.Brush(Ui.P.Line);
        internal readonly SolidColorBrush Hover = Ui.Brush(Ui.P.Raised), Press = Ui.Brush(Ui.P.Raised);
        internal readonly SolidColorBrush Accent = Ui.Brush(Ui.P.Accent), OnAccent = Ui.Brush(Ui.P.OnAccent);
        internal readonly SolidColorBrush AccentHover = Ui.Brush(Ui.P.AccentHover), AccentPress = Ui.Brush(Ui.P.AccentPressed);
        internal readonly SolidColorBrush Danger = Ui.Brush(Ui.P.Danger);
        internal readonly LinearGradientBrush Wash = new() {
            StartPoint = new(.37, 0), EndPoint = new(.63, 1),
            GradientStops = { new() { Offset = 0 }, new() { Offset = .76 } }
        };
        internal Brush Panel => Ui.IsMinimal ? Deep : Wash;
        internal readonly LinearGradientBrush Relief = new() {
            StartPoint = new(0, 0), EndPoint = new(0, 1),
            GradientStops = { new() { Offset = 0 }, new() { Offset = .36 }, new() { Offset = 1 } }
        };

        internal void Apply(Dictionary<string, string> theme)
        {
            Top.Color = Wash.GradientStops[0].Color = ArtistThemes.Color(theme["--of-top"]);
            Deep.Color = Wash.GradientStops[1].Color = ArtistThemes.Color(theme["--of-bg"]);
            Text.Color = ArtistThemes.Color(theme["--text"]);
            Muted.Color = ArtistThemes.Color(theme["--of-muted"]);
            Hairline.Color = ArtistThemes.Color(theme["--of-hair"]);
            Lift.Color = ArtistThemes.Color(theme["--of-lift"]);
            Accent.Color = ArtistThemes.Color(theme["--of-accent"]);
            OnAccent.Color = ArtistThemes.Color(theme["--of-ink"] == "#fff" ? "#ffffff" : theme["--of-ink"]);
            Relief.GradientStops[0].Color = ArtistThemes.Mix(Lift.Color, ArtistThemes.Color("#FFFFFF"), .15);
            Relief.GradientStops[1].Color = Lift.Color;
            Relief.GradientStops[2].Color = ArtistThemes.Mix(Lift.Color, ArtistThemes.Color("#000000"), .14);
            Hover.Color = ArtistThemes.Mix(Lift.Color, Text.Color, .09);
            Press.Color = ArtistThemes.Mix(Lift.Color, Text.Color, .16);
            AccentHover.Color = ArtistThemes.Mix(Accent.Color, OnAccent.Color, .08);
            AccentPress.Color = ArtistThemes.Mix(Accent.Color, OnAccent.Color, .16);
            Danger.Color = ArtistThemes.Color(theme["colorScheme"] == "light" ? "#9C1D29" : "#FF9998");
        }

        internal void Style(Button button, bool primary = false, bool flat = false)
        {
            button.Foreground = primary ? OnAccent : Text;
            button.Background = flat ? Ui.Brush("#00000000") : primary ? Accent : Ui.IsClay ? Relief : Ui.IsMinimal ? Deep : Lift;
            button.BorderThickness = new(!flat && !primary && (Ui.IsClay || Ui.IsGlass || Ui.IsMinimal) ? 1 : 0);
            button.BorderBrush = Ui.IsClay ? ClayVisuals.HighlightBorder() : Hairline;
            if (Ui.IsMinimal && !flat) button.CornerRadius = new(4);
            button.Resources["ButtonForegroundPointerOver"] = button.Resources["ButtonForegroundPressed"] = button.Foreground;
            button.Resources["ButtonBackgroundPointerOver"] = primary ? AccentHover : Hover;
            button.Resources["ButtonBackgroundPressed"] = primary ? AccentPress : Press;
            button.Resources["ButtonBorderBrushPointerOver"] = button.Resources["ButtonBorderBrushPressed"] = Hairline;
        }
    }

    private static Uri? ProfileArt(YouTubeSong? song) =>
        App.CheckRun && song?.VideoId == "qaProfile01"
            ? new Uri("ms-appx:///Assets/ScenesPlayer/scenes/3d-horizon.webp")
            : SocialContract.Cover(song);

    private static FrameworkElement ProfileIcon(string id, double size, Brush ink)
    {
        var icon = Ui.Icon(id, size);
        Ui.Tint(icon, ink);
        return icon;
    }

    private static async Task<int[]> BannerSampleAsync(IRandomAccessStream input)
    {
        input.Seek(0);
        var decoder = await BitmapDecoder.CreateAsync(input);
        var pixels = await decoder.GetPixelDataAsync(BitmapPixelFormat.Rgba8, BitmapAlphaMode.Ignore,
            new BitmapTransform { ScaledWidth = 16, ScaledHeight = 16, InterpolationMode = BitmapInterpolationMode.Fant },
            ExifOrientationMode.RespectExifOrientation, ColorManagementMode.DoNotColorManage);
        return pixels.DetachPixelData().Select(x => (int)x).ToArray();
    }
}
