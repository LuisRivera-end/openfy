using System.Runtime.InteropServices.WindowsRuntime;
using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using Openfy.Core;

namespace Openfy.Windows.Views;

/// <summary>
/// The animated «Colorful» presentation (release intro "colorful", Openfy 0.9.0), played once before the Novedades
/// dialog. Same choreography as the PWA (GSAP) and Android (Compose): logo, lettering painted letter by letter with the
/// preset colours, a colour wipe, the coloured style cards fanning in, then the new items and «Explorar». Composition
/// animations on the UI elements' handoff visuals; skipped entirely when Openfy or Windows reduce motion.
/// </summary>
public sealed partial class MainWindow
{
    private Task PlayColorfulIntroAsync(ReleaseNote release, bool force = false)
    {
        var done = new TaskCompletionSource();
        if ((!MotionUi.RichMotion && !force) || root.XamlRoot == null) { done.SetResult(); return done.Task; }

        string[] spectrum = Palette.Presets.Select(p => p.Seed).ToArray();
        var overlay = new Grid { Background = Ui.Brush("#0B0A10"), IsTabStop = false };
        Grid.SetRowSpan(overlay, 99); Grid.SetColumnSpan(overlay, 99);
        Canvas.SetZIndex(overlay, 1000);
        AutomationProperties.SetName(overlay, "Novedades: Colorful");

        // Soft colour blobs drifting behind everything.
        var blobs = new Grid { IsHitTestVisible = false };
        var blobSpecs = new (string Color, HorizontalAlignment H, VerticalAlignment V, double Size)[]
        {
            (spectrum[9], HorizontalAlignment.Left, VerticalAlignment.Top, 520), (spectrum[6], HorizontalAlignment.Right, VerticalAlignment.Top, 460),
            (spectrum[2], HorizontalAlignment.Left, VerticalAlignment.Bottom, 480), (spectrum[0], HorizontalAlignment.Right, VerticalAlignment.Bottom, 540),
        };
        var blobElements = new List<Ellipse>();
        foreach (var (color, h, v, size) in blobSpecs)
        {
            var c = Ui.Brush(color).Color;
            var fill = new RadialGradientBrush();
            fill.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(150, c.R, c.G, c.B), Offset = 0 });
            fill.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(0, c.R, c.G, c.B), Offset = 1 });
            var blob = new Ellipse { Width = size, Height = size, Fill = fill, HorizontalAlignment = h, VerticalAlignment = v, Margin = new(-size / 4) };
            blobs.Children.Add(blob); blobElements.Add(blob);
        }
        overlay.Children.Add(blobs);

        var logo = new Image { Width = 132, Height = 132, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        Openfy.Windows.Services.Branding.SetLogoImage(logo, ThemeStartup.Logo.PngPath);
        var kicker = new TextBlock { Text = $"Novedades · Openfy {release.Version}", FontSize = 14, CharacterSpacing = 120, Foreground = Ui.Brush("#C8C4D4"), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Margin = new(0, -150, 0, 0) };
        var title = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        var letters = new List<TextBlock>();
        foreach (char ch in "Colorful")
        {
            var letter = new TextBlock { Text = ch.ToString(), FontSize = 96, FontWeight = Microsoft.UI.Text.FontWeights.Bold, Foreground = new SolidColorBrush(Ui.Brush("#FFFFFF").Color) };
            title.Children.Add(letter); letters.Add(letter);
        }
        AutomationProperties.SetName(title, "Colorful");
        overlay.Children.Add(logo); overlay.Children.Add(kicker); overlay.Children.Add(title);

        // Style cards: the real coloured styles with the colour each one remembers.
        string highlighted = Themes.IsColor(ThemeStartup.Theme) ? ThemeStartup.Theme : "glass";
        var styleRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 22, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        var styleCards = new List<(Border Card, string Id)>();
        foreach (var id in Themes.Ids.Where(Themes.IsColor))
        {
            var palette = Themes.Get(id, "dark");
            var gradient = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(1, 1) };
            gradient.GradientStops.Add(new GradientStop { Color = Ui.Brush(palette.Accent).Color, Offset = 0 });
            gradient.GradientStops.Add(new GradientStop { Color = Ui.Brush(palette.Bg).Color, Offset = 1 });
            var name = new TextBlock { Text = Themes.Name(id), FontSize = 20, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Ui.Brush(palette.Text), VerticalAlignment = VerticalAlignment.Bottom };
            var card = new Border { Width = 170, Height = 230, CornerRadius = new(22), Background = gradient, Padding = new(18), Child = name, BorderBrush = Ui.Brush(palette.GlassBorder), BorderThickness = new(1) };
            styleRow.Children.Add(card); styleCards.Add((card, id));
        }
        overlay.Children.Add(styleRow);

        // The stripes of the colour wipe.
        var wipe = new Grid { IsHitTestVisible = false };
        var stripes = new List<Rectangle>();
        string[] wipeColors = [spectrum[9], spectrum[6], spectrum[3], spectrum[0]];
        for (int i = 0; i < wipeColors.Length; i++)
        {
            wipe.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            var stripe = new Rectangle { Fill = Ui.Brush(wipeColors[i]) };
            Grid.SetColumn(stripe, i); wipe.Children.Add(stripe); stripes.Add(stripe);
        }

        // The new items of the release and the call to action.
        var news = new StackPanel { Spacing = 14, Width = 520, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        var newsCards = new List<FrameworkElement>();
        var items = release.Items.Where(item => item.Type == "new").Take(3).ToArray();
        for (int i = 0; i < items.Length; i++)
        {
            var dot = new Border { Width = 40, Height = 40, CornerRadius = new(12), Background = Ui.Brush(spectrum[(i * 4 + 1) % spectrum.Length]), VerticalAlignment = VerticalAlignment.Top };
            var text = new TextBlock { Text = items[i].Text, FontSize = 14, TextWrapping = TextWrapping.Wrap, MaxLines = 3, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = Ui.Brush("#ECEAF2"), LineHeight = 20 };
            var row = new Grid { ColumnSpacing = 14 }; row.ColumnDefinitions.Add(new() { Width = GridLength.Auto }); row.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            row.Children.Add(dot); Grid.SetColumn(text, 1); row.Children.Add(text);
            var card = new Border { CornerRadius = new(16), Padding = new(16), Background = Ui.Brush("#FFFFFF12"), BorderBrush = Ui.Brush("#FFFFFF1F"), BorderThickness = new(1), Child = row };
            news.Children.Add(card); newsCards.Add(card);
        }
        var explore = new Button { Content = "Explorar Colorful", HorizontalAlignment = HorizontalAlignment.Center, Padding = new(28, 12, 28, 12), CornerRadius = new(24), Margin = new(0, 8, 0, 0), Background = Ui.Brush(spectrum[0]), Foreground = Ui.Brush("#1B1430"), FontWeight = Microsoft.UI.Text.FontWeights.SemiBold };
        news.Children.Add(explore);
        // Credit for the idea of Colorful (owner request, 0.9.0).
        var credit = new TextBlock { Text = "Colorful nació de una idea de mile.rodrizz", FontSize = 11, Foreground = Ui.Brush("#A9A4B5"), HorizontalAlignment = HorizontalAlignment.Center };
        news.Children.Add(credit);
        overlay.Children.Add(news);
        overlay.Children.Add(wipe);

        var skip = new Button { Content = "Saltar", HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top, Margin = new(24), Background = Ui.Brush("#FFFFFF1A"), Foreground = Ui.Brush("#FFFFFF"), CornerRadius = new(18), Padding = new(16, 8, 16, 8) };
        overlay.Children.Add(skip);

        EventHandler<object>? rendering = null;
        bool closed = false;
        void Close()
        {
            if (closed) return;
            closed = true;
            StopClock();
            root.Children.Remove(overlay);
            done.TrySetResult();
        }
        explore.Click += (_, _) => Close();
        skip.Click += (_, _) => Close();
        overlay.Tapped += (_, args) => { if (args.OriginalSource is not Button) Close(); };
        overlay.KeyDown += (_, args) => { if (args.Key is global::Windows.System.VirtualKey.Escape or global::Windows.System.VirtualKey.Enter) { args.Handled = true; Close(); } };

        // --- choreography (seconds, matching the PWA timeline) -------------------------------------------------------
        // One clock drives every property, like the GSAP timeline: each element/property has ordered segments, and the
        // value at time t comes from the last segment that has started. (Chained Composition animations on the same
        // property cancel each other, which broke the wipe and the fades.)
        static double Power3(double p) => 1 - Math.Pow(1 - p, 3);
        static double Back(double p) { const double s = 1.70158; double q = p - 1; return 1 + (s + 1) * q * q * q + s * q * q; }
        static double InOut(double p) => p < 0.5 ? 4 * p * p * p : 1 - Math.Pow(-2 * p + 2, 3) / 2;
        static double EaseIn(double p) => p * p;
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
            var segment = segments.Last(x => x.Start <= t);
            double p = segment.Duration <= 0 ? 1 : Math.Clamp((t - segment.Start) / segment.Duration, 0, 1);
            return segment.From + (segment.To - segment.From) * segment.Ease(p);
        }
        CompositeTransform TransformOf(FrameworkElement element)
        {
            if (element.RenderTransform is not CompositeTransform transform)
            {
                element.RenderTransform = transform = new CompositeTransform();
                element.RenderTransformOrigin = new(0.5, 0.5);
            }
            return transform;
        }
        // Letter colours: white to a preset colour, painted one after another.
        var paints = letters.Select((letter, i) => (Brush: (SolidColorBrush)letter.Foreground, To: Ui.Brush(spectrum[(i * 3) % spectrum.Length]).Color, Start: 3.4 + i * 0.08)).ToArray();
        var stripeStarts = stripes.Select((_, i) => 4.6 + i * 0.07).ToArray();

        double height = 800;
        void Apply(double t)
        {
            foreach (var ((element, property), segments) in tracks)
            {
                double value = ValueAt(segments, t);
                switch (property)
                {
                    case "Opacity": element.Opacity = value; break;
                    case "X": TransformOf(element).TranslateX = value; break;
                    case "Y": TransformOf(element).TranslateY = value; break;
                    case "Scale": var scale = TransformOf(element); scale.ScaleX = value; scale.ScaleY = value; break;
                    case "ScaleY": TransformOf(element).ScaleY = value; break;
                    case "Rotation": TransformOf(element).Rotation = value; break;
                }
            }
            // The wipe grows from the bottom and leaves through the top: swap the pivot once each stripe is full.
            for (int i = 0; i < stripes.Count; i++) stripes[i].RenderTransformOrigin = new(0.5, t < stripeStarts[i] + 0.5 ? 1 : 0);
            foreach (var (brush, to, start) in paints)
            {
                double p = Math.Clamp((t - start) / 0.35, 0, 1);
                byte Mix(byte a, byte b) => (byte)Math.Round(a + (b - a) * p);
                brush.Color = global::Windows.UI.Color.FromArgb(255, Mix(255, to.R), Mix(255, to.G), Mix(255, to.B));
            }
        }

        const double End = 11.2;
        var clock = new System.Diagnostics.Stopwatch();
        rendering = (_, _) =>
        {
            double t = clock.Elapsed.TotalSeconds;
            Apply(Math.Min(t, End));
            if (t >= End && rendering != null) { Microsoft.UI.Xaml.Media.CompositionTarget.Rendering -= rendering; rendering = null; }
        };
        void StopClock() { if (rendering != null) { Microsoft.UI.Xaml.Media.CompositionTarget.Rendering -= rendering; rendering = null; } }
        overlay.Unloaded += (_, _) => StopClock();

        overlay.Loaded += (_, _) =>
        {
            height = Math.Max(root.ActualHeight, 600);
            // 1. Logo spins in with a bounce while the blobs fade in and drift.
            Tween(logo, "Scale", 0, 1, 0, 0.9, Back); Tween(logo, "Rotation", -180, 0, 0, 0.9, Back);
            for (int i = 0; i < blobElements.Count; i++)
            {
                Tween(blobElements[i], "Opacity", 0, 1, 0.2, 1.4, Power3);
                Tween(blobElements[i], "X", 0, i % 2 == 0 ? 90 : -90, 0.2, 11, InOut);
                Tween(blobElements[i], "Y", 0, i < 2 ? 70 : -70, 0.2, 11, InOut);
            }
            // 2. Logo rises, lettering enters letter by letter (then painted, see Apply).
            Tween(logo, "Y", 0, -height * 0.28, 1.9, 0.7, InOut); Tween(logo, "Scale", 1, 0.45, 1.9, 0.7, InOut);
            for (int i = 0; i < letters.Count; i++)
            {
                Tween(letters[i], "Y", 80, 0, 2.3 + i * 0.06, 0.6, Back);
                Tween(letters[i], "Opacity", 0, 1, 2.3 + i * 0.06, 0.6, Power3);
            }
            Tween(kicker, "Opacity", 0, 0.85, 2.8, 0.5, Power3);
            // 3. Colour wipe: each stripe grows to full height, then shrinks towards the top; the intro text leaves underneath.
            for (int i = 0; i < stripes.Count; i++)
            {
                Tween(stripes[i], "ScaleY", 0, 1, stripeStarts[i], 0.5, EaseIn);
                Tween(stripes[i], "ScaleY", 1, 0, stripeStarts[i] + 0.55, 0.5, Power3);
            }
            Tween(logo, "Opacity", 1, 1, 0, 0, Power3); Tween(logo, "Opacity", 1, 0, 5.15, 0.01, Power3);
            Tween(kicker, "Opacity", 0.85, 0, 5.15, 0.01, Power3);
            Tween(title, "Opacity", 1, 1, 0, 0, Power3); Tween(title, "Opacity", 1, 0, 5.15, 0.01, Power3);
            // 4. The coloured style cards fan in, the active style stands out, then they leave.
            for (int i = 0; i < styleCards.Count; i++)
            {
                var card = styleCards[i].Card;
                double at = 6.0 + i * 0.1;
                Tween(card, "Y", 120, 0, at, 0.8, Back);
                Tween(card, "Opacity", 0, 1, at, 0.5, Power3);
                Tween(card, "Rotation", (i - (styleCards.Count - 1) / 2.0) * 8, 0, at, 0.8, Back);
                Tween(card, "Scale", 1, styleCards[i].Id == highlighted ? 1.12 : 0.92, 7.6, 0.4, Power3);
                Tween(card, "Y", 0, -60, 8.5 + i * 0.06, 0.5, EaseIn);
                Tween(card, "Opacity", 1, 0, 8.5 + i * 0.06, 0.5, EaseIn);
            }
            // 5. The new items enter with a stagger, then «Explorar» and the credit line.
            for (int i = 0; i < newsCards.Count; i++)
            {
                Tween(newsCards[i], "X", -40, 0, 9.2 + i * 0.15, 0.6, Power3);
                Tween(newsCards[i], "Opacity", 0, 1, 9.2 + i * 0.15, 0.6, Power3);
            }
            Tween(explore, "Y", 20, 0, 9.9 + newsCards.Count * 0.15, 0.5, Back);
            Tween(explore, "Opacity", 0, 1, 9.9 + newsCards.Count * 0.15, 0.5, Power3);
            Tween(credit, "Opacity", 0, 1, 10.4 + newsCards.Count * 0.15, 0.5, Power3);
            Apply(0);
            clock.Start();
            Microsoft.UI.Xaml.Media.CompositionTarget.Rendering += rendering;
            skip.Focus(FocusState.Programmatic);
        };

        root.Children.Add(overlay);
        return done.Task;
    }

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
        foreach (double at in new[] { 0.5, 1.2, 2.6, 3.9, 4.9, 5.4, 6.6, 7.9, 9.0, 10.6, 11.6 })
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
