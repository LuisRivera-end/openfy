using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Openfy.Core;

namespace Openfy.Windows.Views;

/// <summary>
/// The animated «Colorful» presentation (release intro "colorful", Openfy 0.9.0, v2 choreography), played once before
/// the Novedades dialog. Driven by a single <see cref="CompositionTarget.Rendering"/> clock as pure functions of elapsed
/// time over <see cref="CompositeTransform"/>, <see cref="PlaneProjection"/>, <see cref="UIElement.Opacity"/> and gradient
/// stop offsets, matching the 30 s, 17-phase timeline across web, Windows and Android (every style shows a new preset each second). Reduced motion jumps straight to the
/// final frame without particles, shimmers or loops.
/// </summary>
public sealed partial class MainWindow
{
    private Task PlayColorfulIntroAsync(ReleaseNote release, bool force = false)
    {
        var done = new TaskCompletionSource();
        if (root.XamlRoot == null) { done.SetResult(); return done.Task; }
        bool reduced = !MotionUi.RichMotion && !force;

        string[] spectrum = Palette.Presets.Select(p => p.Seed).ToArray();
        var overlay = new Grid { Background = Ui.Brush("#0B0A10"), IsTabStop = false };
        Grid.SetRowSpan(overlay, 99); Grid.SetColumnSpan(overlay, 99);
        Canvas.SetZIndex(overlay, 1000);
        AutomationProperties.SetName(overlay, "Novedades: Colorful");

        // Phase 4: soft colour blobs drifting behind everything.
        var blobs = new Grid { IsHitTestVisible = false };
        var blobSpecs = new (string Color, HorizontalAlignment H, VerticalAlignment V, double Size, double Period, double SignX, double SignY)[]
        {
            (spectrum[9], HorizontalAlignment.Left, VerticalAlignment.Top, 520, 5.2, 1, 1),
            (spectrum[6], HorizontalAlignment.Right, VerticalAlignment.Top, 460, 6.1, -1, 1),
            (spectrum[2], HorizontalAlignment.Left, VerticalAlignment.Bottom, 480, 6.8, 1, -1),
            (spectrum[0], HorizontalAlignment.Right, VerticalAlignment.Bottom, 540, 5.6, -1, -1),
        };
        var blobElements = new List<Ellipse>();
        foreach (var (color, h, v, size, _, _, _) in blobSpecs)
        {
            var c = Ui.Brush(color).Color;
            var fill = new RadialGradientBrush();
            fill.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(150, c.R, c.G, c.B), Offset = 0 });
            fill.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(0, c.R, c.G, c.B), Offset = 1 });
            var blob = new Ellipse { Width = size, Height = size, Fill = fill, HorizontalAlignment = h, VerticalAlignment = v, Margin = new(-size / 4), Opacity = 0 };
            blobs.Children.Add(blob); blobElements.Add(blob);
        }
        overlay.Children.Add(blobs);

        // Phase 1 & 3: central ignition dot, logo radial glow halo, and two shockwave rings.
        var whiteColor = Ui.Brush("#FFFFFF").Color;
        var baseInkColor = Ui.Brush("#C8C4D4").Color;
        var ignitionDot = new Ellipse
        {
            Width = 22,
            Height = 22,
            Fill = new SolidColorBrush(whiteColor),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            IsHitTestVisible = false,
            Opacity = 0,
        };
        var haloColor = Ui.Brush(spectrum[0]).Color;
        var logoHaloBrush = new RadialGradientBrush();
        logoHaloBrush.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(200, haloColor.R, haloColor.G, haloColor.B), Offset = 0 });
        logoHaloBrush.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(90, whiteColor.R, whiteColor.G, whiteColor.B), Offset = 0.45 });
        logoHaloBrush.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(0, haloColor.R, haloColor.G, haloColor.B), Offset = 1 });
        var logoHalo = new Ellipse
        {
            Width = 260,
            Height = 260,
            Fill = logoHaloBrush,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            IsHitTestVisible = false,
            Opacity = 0,
        };
        var ring1 = new Ellipse
        {
            Width = 132,
            Height = 132,
            Stroke = Ui.Brush(spectrum[9]),
            StrokeThickness = 2,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            IsHitTestVisible = false,
            Opacity = 0,
        };
        var ring2 = new Ellipse
        {
            Width = 132,
            Height = 132,
            Stroke = Ui.Brush(spectrum[3]),
            StrokeThickness = 2,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            IsHitTestVisible = false,
            Opacity = 0,
        };
        overlay.Children.Add(logoHalo);
        overlay.Children.Add(ring1);
        overlay.Children.Add(ring2);
        overlay.Children.Add(ignitionDot);

        var logo = new Image { Width = 132, Height = 132, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, IsHitTestVisible = false, Opacity = 0 };
        Openfy.Windows.Services.Branding.SetLogoImage(logo, ThemeStartup.Logo.PngPath);
        var kicker = new TextBlock { Text = $"Novedades · Openfy {release.Version}", FontSize = 14, CharacterSpacing = 120, Foreground = Ui.Brush("#C8C4D4"), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Margin = new(0, -150, 0, 0), IsHitTestVisible = false, Opacity = 0 };

        // Phase 6, 7 & 8: 3D scattered letters, diagonal shimmer over base layer, and per-letter colour wave.
        var title = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, IsHitTestVisible = false };
        var letterSeeds = new[] { spectrum[9], spectrum[8], spectrum[6], spectrum[5], spectrum[3], spectrum[2], spectrum[1], spectrum[0] };
        var letters = new List<(Grid Box, TextBlock Base, TextBlock Paint, LinearGradientBrush ShimmerBrush, GradientStop PeakStop, global::Windows.UI.Color TargetColor)>();
        const string word = "Colorful";
        for (int i = 0; i < word.Length; i++)
        {
            string ch = word[i].ToString();
            var shimmerBrush = new LinearGradientBrush
            {
                StartPoint = new(0, 0),
                EndPoint = new(1, 0.36),
                GradientStops =
                {
                    new GradientStop { Color = baseInkColor, Offset = 0 },
                    new GradientStop { Color = baseInkColor, Offset = 0.25 },
                    new GradientStop { Color = baseInkColor, Offset = 0.5 },
                    new GradientStop { Color = baseInkColor, Offset = 0.75 },
                    new GradientStop { Color = baseInkColor, Offset = 1 },
                },
            };
            var baseText = new TextBlock
            {
                Text = ch,
                FontSize = 96,
                FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                Foreground = shimmerBrush,
            };
            var targetColor = Ui.Brush(letterSeeds[i % letterSeeds.Length]).Color;
            var paintText = new TextBlock
            {
                Text = ch,
                FontSize = 96,
                FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                Foreground = new SolidColorBrush(targetColor),
                Opacity = 0,
            };
            var box = new Grid
            {
                Projection = new PlaneProjection { CenterOfRotationX = 0.5, CenterOfRotationY = 0.5 },
                Opacity = 0,
            };
            box.Children.Add(baseText);
            box.Children.Add(paintText);
            title.Children.Add(box);
            letters.Add((box, baseText, paintText, shimmerBrush, shimmerBrush.GradientStops[2], targetColor));
        }
        AutomationProperties.SetName(title, "Colorful");
        overlay.Children.Add(logo); overlay.Children.Add(kicker); overlay.Children.Add(title);

        // Phase 10 & 11: style cards fanning in with 3D Y-flip (backface hidden) and active highlight halo.
        string highlighted = Themes.IsColor(ThemeStartup.Theme) ? ThemeStartup.Theme : "glass";
        var styleRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 22, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, IsHitTestVisible = false };
        var styleCards = new List<(Grid Slot, Border Card, Border AccentBorder, Border Halo, PlaneProjection Projection, string Id)>();
        var cardLooks = new List<IntroCardLook>();
        foreach (var id in Themes.Ids.Where(Themes.IsColor))
        {
            var palette = Themes.Get(id, "dark");
            var choice = ThemeColors.For(Themes.Colors, id);
            string baseLabel = choice.Custom is not null ? "Personalizado" : (Palette.Presets.FirstOrDefault(p => p.Id == choice.Preset) ?? Palette.Presets[0]).Name.GetValueOrDefault("es", "");
            var baseColors = new IntroCardColors(Ui.Brush(palette.Accent).Color, Ui.Brush(palette.Bg).Color, Ui.Brush(palette.Text).Color, Ui.Brush(palette.GlassBorder).Color, baseLabel);
            var reference = Themes.Reference(id, "dark");
            var presetColors = Palette.Presets.Select(preset =>
            {
                var tokens = Palette.Transfer(reference.Tokens, reference.Clay, preset.Seed).Tokens;
                string border = tokens.GetValueOrDefault("glassBorder") is { Length: > 0 } glassBorder && glassBorder.StartsWith('#') ? glassBorder : tokens["line"];
                return new IntroCardColors(Ui.Brush(tokens["accent"]).Color, Ui.Brush(tokens["bg"]).Color, Ui.Brush(tokens["text"]).Color, Ui.Brush(border).Color, preset.Name.GetValueOrDefault("es", preset.Id));
            }).ToArray();

            var accentColor = baseColors.Accent;
            var haloBrush = new RadialGradientBrush();
            haloBrush.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(190, accentColor.R, accentColor.G, accentColor.B), Offset = 0 });
            haloBrush.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(0, accentColor.R, accentColor.G, accentColor.B), Offset = 1 });
            var halo = new Border { Margin = new(-22), CornerRadius = new(36), Background = haloBrush, IsHitTestVisible = false, Opacity = 0 };

            var gradient = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(1, 1) };
            gradient.GradientStops.Add(new GradientStop { Color = accentColor, Offset = 0 });
            gradient.GradientStops.Add(new GradientStop { Color = baseColors.Bg, Offset = 1 });

            var textBrush = new SolidColorBrush(baseColors.Text);
            var colorLabel = new TextBlock { Text = baseLabel, FontSize = 12, CharacterSpacing = 40, Opacity = 0.8, Foreground = textBrush };
            var name = new TextBlock { Text = Themes.Name(id), FontSize = 20, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = textBrush };
            var labels = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Bottom, Margin = new(18) };
            labels.Children.Add(colorLabel);
            labels.Children.Add(name);
            var accentBrush = new SolidColorBrush(accentColor);
            var accentBorder = new Border { CornerRadius = new(22), BorderBrush = accentBrush, BorderThickness = new(2), IsHitTestVisible = false, Opacity = 0 };
            var cardContent = new Grid();
            cardContent.Children.Add(labels);
            cardContent.Children.Add(accentBorder);

            var projection = new PlaneProjection { CenterOfRotationX = 0.5, CenterOfRotationY = 0.5 };
            var borderBrush = new SolidColorBrush(baseColors.Border);
            var card = new Border { Width = 170, Height = 230, CornerRadius = new(22), Background = gradient, BorderBrush = borderBrush, BorderThickness = new(1), Projection = projection, Child = cardContent };
            var slot = new Grid { Width = 170, Height = 230, Opacity = 0 };
            slot.Children.Add(halo);
            slot.Children.Add(card);
            styleRow.Children.Add(slot);
            styleCards.Add((slot, card, accentBorder, halo, projection, id));
            cardLooks.Add(new IntroCardLook(baseColors, presetColors, gradient, textBrush, borderBrush, accentBrush, haloBrush, colorLabel));
        }
        overlay.Children.Add(styleRow);

        // Phase 12, 13 & 14: release items (left 2 px accent bar + icon pop), CTA with looping diagonal sheen, and credit.
        var news = new StackPanel { Spacing = 14, Width = 520, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        var newsCards = new List<(Border Card, Border Dot, Border AccentBar)>();
        var items = release.Items.Where(item => item.Type == "new").Take(3).ToArray();
        for (int i = 0; i < items.Length; i++)
        {
            string itemColor = spectrum[(i * 4 + 1) % spectrum.Length];
            var dot = new Border { Width = 40, Height = 40, CornerRadius = new(12), Background = new SolidColorBrush(Ui.Brush(itemColor).Color), VerticalAlignment = VerticalAlignment.Top, Opacity = 0 };
            var text = new TextBlock { Text = items[i].Text, FontSize = 14, TextWrapping = TextWrapping.Wrap, MaxLines = 3, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = Ui.Brush("#ECEAF2"), LineHeight = 20 };
            var row = new Grid { ColumnSpacing = 14, Margin = new(16) };
            row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            row.Children.Add(dot); Grid.SetColumn(text, 1); row.Children.Add(text);

            var accentBar = new Border
            {
                Width = 2,
                CornerRadius = new(1),
                Background = new SolidColorBrush(Ui.Brush(itemColor).Color),
                HorizontalAlignment = HorizontalAlignment.Left,
                VerticalAlignment = VerticalAlignment.Stretch,
                Margin = new(0, 10, 0, 10),
                RenderTransformOrigin = new(0.5, 0.5),
            };
            var cardInner = new Grid();
            cardInner.Children.Add(accentBar);
            cardInner.Children.Add(row);

            var card = new Border { CornerRadius = new(16), Background = Ui.Brush("#FFFFFF12"), BorderBrush = Ui.Brush("#FFFFFF1F"), BorderThickness = new(1), Child = cardInner, Opacity = 0 };
            news.Children.Add(card); newsCards.Add((card, dot, accentBar));
        }

        var exploreWrap = new Grid { HorizontalAlignment = HorizontalAlignment.Center, Margin = new(0, 8, 0, 0), Opacity = 0 };
        var explore = new Button
        {
            Content = "Explorar Colorful",
            HorizontalAlignment = HorizontalAlignment.Center,
            MinWidth = 44,
            MinHeight = 44,
            Padding = new(28, 12, 28, 12),
            CornerRadius = new(24),
            Background = Ui.Brush(spectrum[0]),
            Foreground = Ui.Brush("#1B1430"),
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            FocusVisualPrimaryBrush = new SolidColorBrush(whiteColor),
            FocusVisualPrimaryThickness = new(2),
            FocusVisualMargin = new(-3),
            IsTabStop = false,
            IsHitTestVisible = false,
        };
        var clearWhite = global::Windows.UI.Color.FromArgb(0, whiteColor.R, whiteColor.G, whiteColor.B);
        var peakWhite = global::Windows.UI.Color.FromArgb(145, whiteColor.R, whiteColor.G, whiteColor.B);
        var exploreShimmerBrush = new LinearGradientBrush
        {
            StartPoint = new(0, 0),
            EndPoint = new(1, 0.36),
            GradientStops =
            {
                new GradientStop { Color = clearWhite, Offset = 0 },
                new GradientStop { Color = peakWhite, Offset = 0.15 },
                new GradientStop { Color = clearWhite, Offset = 0.3 },
            },
        };
        var exploreShimmer = new Border { CornerRadius = new(24), Background = exploreShimmerBrush, IsHitTestVisible = false, Opacity = 0 };
        exploreWrap.Children.Add(explore);
        exploreWrap.Children.Add(exploreShimmer);
        news.Children.Add(exploreWrap);

        // Credit for the idea of Colorful (owner request, 0.9.0).
        var credit = new TextBlock { Text = "Colorful nació de una idea de mile.rodrizz", FontSize = 11, Foreground = Ui.Brush("#A9A4B5"), HorizontalAlignment = HorizontalAlignment.Center, Opacity = 0 };
        news.Children.Add(credit);
        overlay.Children.Add(news);

        // Phase 9: 8-stripe diagonal curtain skewed -12 deg, wider than the screen to prevent corner gaps.
        var wipe = new Grid
        {
            IsHitTestVisible = false,
            Margin = new(-360, -40, -360, -40),
            RenderTransformOrigin = new(0.5, 0.5),
            RenderTransform = new CompositeTransform { SkewX = -12 },
        };
        var stripes = new List<Rectangle>();
        string[] wipeColors = [spectrum[9], spectrum[8], spectrum[6], spectrum[5], spectrum[3], spectrum[2], spectrum[1], spectrum[0]];
        for (int i = 0; i < wipeColors.Length; i++)
        {
            wipe.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            var stripe = new Rectangle { Fill = Ui.Brush(wipeColors[i]), Margin = new(-0.5, 0, -0.5, 0), RenderTransformOrigin = new(0.5, 1), RenderTransform = new CompositeTransform { ScaleY = 0 } };
            Grid.SetColumn(stripe, i); wipe.Children.Add(stripe); stripes.Add(stripe);
        }
        overlay.Children.Add(wipe);

        // Reusable particle pool (max 24 simultaneous ellipses, 4 to 10 px, never allocated during playback).
        const int ParticlePoolSize = 24;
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
                Width = size,
                Height = size,
                Fill = brush,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                RenderTransformOrigin = new(0.5, 0.5),
                RenderTransform = transform,
                IsHitTestVisible = false,
                Opacity = 0,
            };
            particles[i] = dot;
            particleBrushes[i] = brush;
            particleTransforms[i] = transform;
            particlesLayer.Children.Add(dot);
        }
        overlay.Children.Add(particlesLayer);

        var skip = new Button
        {
            Content = "Saltar",
            HorizontalAlignment = HorizontalAlignment.Right,
            VerticalAlignment = VerticalAlignment.Top,
            Margin = new(24),
            MinWidth = 44,
            MinHeight = 44,
            Background = Ui.Brush("#FFFFFF1A"),
            Foreground = new SolidColorBrush(whiteColor),
            CornerRadius = new(18),
            Padding = new(16, 8, 16, 8),
            FocusVisualPrimaryBrush = new SolidColorBrush(whiteColor),
            FocusVisualPrimaryThickness = new(2),
            FocusVisualMargin = new(-3),
        };
        overlay.Children.Add(skip);

        EventHandler<object>? rendering = null;
        bool closed = false;
        bool finalStageInteractive = false;
        void StopClock() { if (rendering != null) { Microsoft.UI.Xaml.Media.CompositionTarget.Rendering -= rendering; rendering = null; } }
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
        overlay.KeyDown += (_, args) =>
        {
            if (args.Key is global::Windows.System.VirtualKey.Escape or global::Windows.System.VirtualKey.Enter)
            {
                args.Handled = true;
                Close();
                return;
            }
            if (args.Key == global::Windows.System.VirtualKey.Tab)
            {
                args.Handled = true;
                if (!finalStageInteractive) { skip.Focus(FocusState.Keyboard); return; }
                bool shift = InputKeyboardSource.GetKeyStateForCurrentThread(global::Windows.System.VirtualKey.Shift).HasFlag(global::Windows.UI.Core.CoreVirtualKeyStates.Down);
                var focused = FocusManager.GetFocusedElement(overlay.XamlRoot);
                var next = ReferenceEquals(focused, skip) ? explore : ReferenceEquals(focused, explore) ? skip : (shift ? explore : skip);
                next.Focus(FocusState.Keyboard);
            }
        };

        // --- single-clock choreography (seconds, matching the v2 spec) ----------------------------------------------
        // Hand-written easing functions (no chained Composition animations that would cancel each other).
        static double Power2In(double p) => p * p;
        static double Power2Out(double p) => 1 - (1 - p) * (1 - p);
        static double Power2InOut(double p) => p < 0.5 ? 2 * p * p : 1 - Math.Pow(-2 * p + 2, 2) / 2;
        static double Power3In(double p) => p * p * p;
        static double Power3Out(double p) => 1 - Math.Pow(1 - p, 3);
        static double Power4Out(double p) => 1 - Math.Pow(1 - p, 4);
        static double ExpoOut(double p) => p >= 1 ? 1 : 1 - Math.Pow(2, -10 * p);
        static double SineInOut(double p) => -(Math.Cos(Math.PI * p) - 1) / 2;
        static Func<double, double> BackOut(double s) => p => { double q = p - 1; return 1 + (s + 1) * q * q * q + s * q * q; };
        static byte LerpByte(byte a, byte b, double p) => (byte)Math.Round(a + (b - a) * p);
        static global::Windows.UI.Color MixColor(global::Windows.UI.Color a, global::Windows.UI.Color b, double p) =>
            global::Windows.UI.Color.FromArgb(LerpByte(a.A, b.A, p), LerpByte(a.R, b.R, p), LerpByte(a.G, b.G, p), LerpByte(a.B, b.B, p));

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
            {
                if (segments[i].Start <= t) { segment = segments[i]; break; }
            }
            double p = segment.Duration <= 0 ? 1 : Math.Clamp((t - segment.Start) / segment.Duration, 0, 1);
            return segment.From + (segment.To - segment.From) * segment.Ease(p);
        }
        static CompositeTransform TransformOf(FrameworkElement element)
        {
            if (element.RenderTransform is not CompositeTransform transform)
            {
                element.RenderTransform = transform = new CompositeTransform();
                element.RenderTransformOrigin = new(0.5, 0.5);
            }
            return transform;
        }

        double width = 1000;
        double height = 800;
        double[] letterOffsetsX = Enumerable.Range(0, word.Length).Select(i => (i - (word.Length - 1) / 2.0) * 44).ToArray();
        bool letterOffsetsMeasured = false;
        double exploreOriginX = 0;
        double exploreOriginY = 120;
        bool exploreOriginMeasured = false;

        void RefreshMeasurements()
        {
            if (overlay.ActualWidth > 0) width = overlay.ActualWidth;
            if (overlay.ActualHeight > 0) height = overlay.ActualHeight;
            if (!letterOffsetsMeasured && title.ActualWidth > 0)
            {
                double half = title.ActualWidth / 2;
                for (int i = 0; i < letters.Count; i++)
                {
                    var pt = letters[i].Box.TransformToVisual(title).TransformPoint(new(letters[i].Box.ActualWidth / 2, 0));
                    letterOffsetsX[i] = pt.X - half;
                }
                letterOffsetsMeasured = true;
            }
            if (!exploreOriginMeasured && explore.ActualWidth > 0 && overlay.ActualWidth > 0)
            {
                var pt = explore.TransformToVisual(overlay).TransformPoint(new(explore.ActualWidth / 2, explore.ActualHeight / 2));
                exploreOriginX = pt.X - overlay.ActualWidth / 2;
                exploreOriginY = pt.Y - overlay.ActualHeight / 2;
                exploreOriginMeasured = true;
            }
        }

        var spectrumColors = spectrum.Select(hex => Ui.Brush(hex).Color).ToArray();
        var letterTracks = letters.Select(letter => new IntroColorTrack(letter.TargetColor)).ToArray();
        var newsTracks = newsCards.Select(news => new IntroColorTrack(((SolidColorBrush)news.Dot.Background).Color)).ToArray();

        void ApplyColors(double t)
        {
            for (int i = 0; i < letters.Count; i++) ((SolidColorBrush)letters[i].Paint.Foreground).Color = letterTracks[i].At(t);
            foreach (var look in cardLooks) look.Apply(t);
            for (int i = 0; i < newsCards.Count; i++)
            {
                var color = newsTracks[i].At(t);
                ((SolidColorBrush)newsCards[i].Dot.Background).Color = color;
                ((SolidColorBrush)newsCards[i].AccentBar.Background).Color = color;
            }
        }
        var cardRotY = new double[styleCards.Count];
        var cardSlotOpacity = new double[styleCards.Count];
        var cardRotYTracks = new List<(double Start, double Duration, double From, double To, Func<double, double> Ease)>[styleCards.Count];
        var letterRotXTracks = new List<(double Start, double Duration, double From, double To, Func<double, double> Ease)>[letters.Count];
        var letterRotYTracks = new List<(double Start, double Duration, double From, double To, Func<double, double> Ease)>[letters.Count];
        for (int i = 0; i < styleCards.Count; i++) cardRotYTracks[i] = [];
        for (int i = 0; i < letters.Count; i++) { letterRotXTracks[i] = []; letterRotYTracks[i] = []; }

        void SetFinalFrame()
        {
            finalStageInteractive = true;
            explore.IsTabStop = true;
            explore.IsHitTestVisible = true;
            for (int i = 0; i < blobElements.Count; i++)
            {
                blobElements[i].Opacity = 0.72;
                var tr = TransformOf(blobElements[i]);
                tr.TranslateX = blobSpecs[i].SignX * width * 0.08;
                tr.TranslateY = blobSpecs[i].SignY * height * 0.06;
                tr.Rotation = 0;
            }
            ignitionDot.Opacity = 0;
            logoHalo.Opacity = 0;
            ring1.Opacity = 0;
            ring2.Opacity = 0;
            logo.Opacity = 0;
            kicker.Opacity = 0;
            title.Opacity = 0;
            foreach (var stripe in stripes) TransformOf(stripe).ScaleY = 0;
            foreach (var card in styleCards) card.Slot.Opacity = 0;
            foreach (var p in particles) p.Opacity = 0;
            foreach (var (card, dot, accentBar) in newsCards)
            {
                card.Opacity = 1;
                TransformOf(card).TranslateX = 0;
                dot.Opacity = 1;
                var dotTr = TransformOf(dot); dotTr.ScaleX = 1; dotTr.ScaleY = 1;
                TransformOf(accentBar).ScaleY = 1;
            }
            exploreWrap.Opacity = 1;
            var expTr = TransformOf(exploreWrap); expTr.TranslateY = 0; expTr.ScaleX = 1; expTr.ScaleY = 1;
            exploreShimmer.Opacity = 0;
            credit.Opacity = 1;
            TransformOf(credit).TranslateY = 0;
        }

        void ApplyAmbientBlobs(double t)
        {
            for (int i = 0; i < blobElements.Count; i++)
            {
                var (_, _, _, _, period, sx, sy) = blobSpecs[i];
                double spreadP = Math.Clamp((t - 1.40) / 1.40, 0, 1);
                double spread = Power3Out(spreadP);
                double baseOpacity = spread * 0.85;
                double driftRamp = spreadP <= 0 ? 0 : SineInOut(Math.Clamp((t - 1.40) / 1.40, 0, 1));
                double wave = Math.Sin(2 * Math.PI * Math.Max(0, t - 1.40) / period);
                var tr = TransformOf(blobElements[i]);
                tr.TranslateX = sx * 90 * spread + wave * (width * 0.06) * driftRamp * sx;
                tr.TranslateY = sy * 70 * spread + Math.Cos(2 * Math.PI * Math.Max(0, t - 1.40) / (period * 1.13)) * (height * 0.06) * driftRamp * sy;
                tr.Rotation = wave * 8.0 * driftRamp;
                blobElements[i].Opacity = baseOpacity;
            }
        }

        void ApplyTitleShimmer(double t)
        {
            if (t < 4.00 || t > 4.72)
            {
                for (int i = 0; i < letters.Count; i++)
                {
                    if (letters[i].PeakStop.Color != baseInkColor)
                    {
                        foreach (var stop in letters[i].ShimmerBrush.GradientStops) stop.Color = baseInkColor;
                    }
                }
                return;
            }
            double sweep = SineInOut(Math.Clamp((t - 4.00) / 0.70, 0, 1));
            for (int i = 0; i < letters.Count; i++)
            {
                double local = sweep * (letters.Count + 1.6) - 0.8 - i;
                double intensity = Math.Clamp(1 - Math.Abs(local - 0.5) / 0.9, 0, 1);
                var peak = MixColor(baseInkColor, whiteColor, 0.85 * intensity);
                var stops = letters[i].ShimmerBrush.GradientStops;
                stops[1].Offset = Math.Clamp(local - 0.35, 0, 1);
                stops[2].Offset = Math.Clamp(local, 0, 1);
                stops[2].Color = peak;
                stops[3].Offset = Math.Clamp(local + 0.35, 0, 1);
            }
        }

        void ApplyParticles(double t)
        {
            double vmin = Math.Min(width, height) * 0.01;
            int activeCount = 0;

            if (t < 1.70)
            {
                // Phase 1 & 2: 12 spectrum particles emerge radially (0..0.90), orbit 120 deg & fuse (0.60..1.70).
                activeCount = 12;
                double maxRadius = 22 * vmin;
                double orbitP = Power2InOut(Math.Clamp((t - 0.60) / 0.92, 0, 1));
                double orbitAngle = orbitP * (2 * Math.PI / 3);
                for (int i = 0; i < 12; i++)
                {
                    double start1 = i * 0.03;
                    double outP = ExpoOut(Math.Clamp((t - start1) / 0.57, 0, 1));
                    double inStart = 0.78 + i * 0.012;
                    double inP = Power3In(Math.Clamp((t - inStart) / 0.72, 0, 1));
                    double radius = maxRadius * outP * (1 - inP);
                    double angle = -Math.PI / 2 + i * (2 * Math.PI / 12) + orbitAngle;
                    double scale = 1 - 0.6 * inP;
                    double fadeIn = Math.Clamp((t - start1) / 0.06, 0, 1);
                    double fadeOut = 1 - Math.Clamp((t - (inStart + 0.62)) / 0.14, 0, 1);

                    particleBrushes[i].Color = spectrumColors[i % spectrumColors.Length];
                    var tr = particleTransforms[i];
                    tr.TranslateX = radius * Math.Cos(angle);
                    tr.TranslateY = radius * Math.Sin(angle);
                    tr.ScaleX = scale;
                    tr.ScaleY = scale;
                    particles[i].Opacity = fadeIn * fadeOut;
                }
            }
            else if (t >= 4.60 && t <= 5.65)
            {
                // Phase 8: 2 particles per painted letter jump upward (y -40, x +-20, 0.6s).
                activeCount = letters.Count * 2;
                for (int i = 0; i < letters.Count; i++)
                {
                    double start = 4.60 + i * 0.06;
                    for (int j = 0; j < 2; j++)
                    {
                        int idx = i * 2 + j;
                        if (t < start || t > start + 0.60)
                        {
                            particles[idx].Opacity = 0;
                            continue;
                        }
                        double p = (t - start) / 0.60;
                        double ease = Power2Out(p);
                        double dx = (j == 0 ? -1 : 1) * (14 + (i % 3) * 3);
                        particleBrushes[idx].Color = letters[i].TargetColor;
                        var tr = particleTransforms[idx];
                        tr.TranslateX = letterOffsetsX[i] + dx * ease;
                        tr.TranslateY = -18 - 40 * ease;
                        double scale = 1 - 0.45 * ease;
                        tr.ScaleX = scale;
                        tr.ScaleY = scale;
                        particles[idx].Opacity = 1 - p;
                    }
                }
            }
            else if (t >= IntroCtaBurst && t <= IntroCtaBurst + 0.85)
            {
                // Phase 13: 16-particle radial burst from the Explorar button (60..120 px, 0.8s, expo.out).
                activeCount = 16;
                double p = Math.Clamp((t - IntroCtaBurst) / 0.80, 0, 1);
                double ease = ExpoOut(p);
                for (int i = 0; i < 16; i++)
                {
                    double angle = i * (2 * Math.PI / 16) + (i % 2 == 0 ? 0.08 : -0.08);
                    double distance = 60 + ((i * 37) % 61);
                    particleBrushes[i].Color = spectrumColors[i % spectrumColors.Length];
                    var tr = particleTransforms[i];
                    tr.TranslateX = exploreOriginX + Math.Cos(angle) * distance * ease;
                    tr.TranslateY = exploreOriginY + Math.Sin(angle) * distance * ease;
                    double scale = 1 - 0.5 * ease;
                    tr.ScaleX = scale;
                    tr.ScaleY = scale;
                    particles[i].Opacity = 1 - ease;
                }
            }

            for (int i = activeCount; i < ParticlePoolSize; i++)
            {
                if (particles[i].Opacity != 0) particles[i].Opacity = 0;
            }
        }

        void ApplyExploreShimmer(double t)
        {
            if (t < IntroCtaSheen)
            {
                if (exploreShimmer.Opacity != 0) exploreShimmer.Opacity = 0;
                return;
            }
            double cycle = (t - IntroCtaSheen) % 2.50;
            if (cycle > 0.85)
            {
                if (exploreShimmer.Opacity != 0) exploreShimmer.Opacity = 0;
                return;
            }
            double p = Power2InOut(cycle / 0.85);
            double center = -0.25 + 1.50 * p;
            var stops = exploreShimmerBrush.GradientStops;
            stops[0].Offset = center - 0.18;
            stops[1].Offset = center;
            stops[2].Offset = center + 0.18;
            exploreShimmer.Opacity = Math.Sin(Math.PI * (cycle / 0.85));
        }

        const double TimelineEnd = IntroEnd;
        bool mainSettled = false;
        bool? stripesPivotTop = null;
        void Apply(double t)
        {
            RefreshMeasurements();
            ApplyAmbientBlobs(t);
            ApplyExploreShimmer(t);

            // Rendering pauses while the window is minimised or covered; always land on the
            // final frame once, even when the first tick after resuming is past the end.
            if (!mainSettled)
            {
                if (t >= TimelineEnd) mainSettled = true;
                double mainT = Math.Min(t, TimelineEnd);
                foreach (var ((element, property), segments) in tracks)
                {
                    double value = ValueAt(segments, mainT);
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

                // 3D projections on letters (Phase 6) and style cards (Phase 10, hiding back faces).
                for (int i = 0; i < letters.Count; i++)
                {
                    var proj = (PlaneProjection)letters[i].Box.Projection;
                    proj.RotationX = ValueAt(letterRotXTracks[i], mainT);
                    proj.RotationY = ValueAt(letterRotYTracks[i], mainT);
                }
                for (int i = 0; i < styleCards.Count; i++)
                {
                    cardRotY[i] = ValueAt(cardRotYTracks[i], mainT);
                    styleCards[i].Projection.RotationY = cardRotY[i];
                    cardSlotOpacity[i] = styleCards[i].Slot.Opacity;
                    styleCards[i].Slot.Opacity = Math.Abs(cardRotY[i]) >= 90 ? 0 : cardSlotOpacity[i];
                }

                // Phase 9: flip stripe pivot from bottom to top at 6.55s once the screen is covered.
                bool pivotTop = mainT >= IntroCurtainSwap;
                if (stripesPivotTop != pivotTop)
                {
                    stripesPivotTop = pivotTop;
                    for (int i = 0; i < stripes.Count; i++) stripes[i].RenderTransformOrigin = new(0.5, pivotTop ? 0 : 1);
                }

                ApplyTitleShimmer(mainT);
                ApplyParticles(mainT);
                ApplyColors(mainT);
            }

            if (t >= IntroInteractive && !finalStageInteractive)
            {
                finalStageInteractive = true;
                explore.IsTabStop = true;
                explore.IsHitTestVisible = true;
            }
        }

        var clock = new System.Diagnostics.Stopwatch();
        rendering = (_, _) => Apply(clock.Elapsed.TotalSeconds);
        overlay.Unloaded += (_, _) => StopClock();
        overlay.SizeChanged += (_, _) => { letterOffsetsMeasured = false; exploreOriginMeasured = false; RefreshMeasurements(); };

        overlay.Loaded += (_, _) =>
        {
            RefreshMeasurements();
            if (reduced)
            {
                SetFinalFrame();
                skip.Focus(FocusState.Programmatic);
                return;
            }

            // Phase 1: ignition dot at center (0.00..0.90, fades out as particles fuse at 1.50).
            Tween(ignitionDot, "Opacity", 0, 1, 0, 0.18, Power4Out);
            Tween(ignitionDot, "Scale", 0, 1, 0, 0.55, Power4Out);
            Tween(ignitionDot, "Scale", 1, 1.4, 1.42, 0.16, Power3In);
            Tween(ignitionDot, "Opacity", 1, 0, 1.42, 0.16, Power3In);

            // Phase 2 & 3: logo pops in at 1.50 (back.out(2.2)) with two shockwave rings and radial glow halo.
            Tween(logo, "Opacity", 0, 1, 1.50, 0.08, Power3Out);
            Tween(logo, "Scale", 0, 1, 1.50, 0.70, BackOut(2.2));
            Tween(logo, "Rotation", -120, 0, 1.50, 0.70, BackOut(2.2));
            Tween(logoHalo, "Opacity", 0, 0.8, 1.50, 0.25, Power2Out);
            Tween(logoHalo, "Opacity", 0.8, 0, 1.75, 0.55, SineInOut);
            Tween(logoHalo, "Scale", 0.7, 1.35, 1.50, 0.80, ExpoOut);
            Tween(ring1, "Scale", 0.3, 3.2, 1.50, 0.68, ExpoOut);
            Tween(ring1, "Opacity", 0.9, 0, 1.50, 0.68, ExpoOut);
            Tween(ring2, "Scale", 0.3, 3.2, 1.62, 0.68, ExpoOut);
            Tween(ring2, "Opacity", 0.9, 0, 1.62, 0.68, ExpoOut);

            // Phase 5: logo steps aside (2.40..3.10).
            Tween(logo, "Y", 0, -height * 0.28, 2.40, 0.70, Power2InOut);
            Tween(logo, "Scale", 1, 0.4, 2.40, 0.70, Power2InOut);

            // Phase 6: 3D scattered title letters entering from center (2.70..3.90, back.out(1.6)) + kicker at 3.40.
            var scatterX = new[] { -60.0, 48.0, -36.0, 28.0, -28.0, 36.0, -48.0, 60.0 };
            var scatterY = new[] { -120.0, 108.0, -96.0, 120.0, -110.0, 96.0, -120.0, 112.0 };
            var scatterRotY = new[] { -40.0, 36.0, -32.0, 28.0, -28.0, 32.0, -36.0, 40.0 };
            for (int i = 0; i < letters.Count; i++)
            {
                int rank = (int)Math.Abs(i - (letters.Count - 1) / 2.0);
                double at = 2.70 + rank * 0.05;
                var box = letters[i].Box;
                Tween(box, "Opacity", 0, 1, at, 0.28, Power3Out);
                Tween(box, "X", scatterX[i], 0, at, 0.82, BackOut(1.6));
                Tween(box, "Y", scatterY[i], 0, at, 0.82, BackOut(1.6));
                Tween(box, "Scale", 0.6, 1, at, 0.82, BackOut(1.6));
                letterRotXTracks[i].Add((at, 0.82, -100, 0, BackOut(1.6)));
                letterRotYTracks[i].Add((at, 0.82, scatterRotY[i], 0, BackOut(1.6)));
            }
            Tween(kicker, "Y", 14, 0, 3.40, 0.50, Power3Out);
            Tween(kicker, "Opacity", 0, 0.85, 3.40, 0.50, Power3Out);

            // Phase 8: colour wave across letters (4.60..5.60, stagger 0.06, sine.inOut wave 0.45s).
            for (int i = 0; i < letters.Count; i++)
            {
                double start = 4.60 + i * 0.06;
                var (box, baseText, paintText, _, _, _) = letters[i];
                Tween(paintText, "Opacity", 0, 1, start, 0.35, Power2Out);
                Tween(baseText, "Opacity", 1, 0, start, 0.35, Power2Out);
                Tween(box, "Y", 0, -18, start, 0.225, SineInOut);
                Tween(box, "Y", -18, 0, start + 0.225, 0.225, SineInOut);
                Tween(box, "Scale", 1, 1.12, start, 0.225, SineInOut);
                Tween(box, "Scale", 1.12, 1, start + 0.225, 0.225, SineInOut);
            }

            // Letters keep cycling (6.0, 7.0, 8.0): each painted letter cross-fades to its neighbour's colour.
            for (int i = 0; i < letters.Count; i++)
            {
                for (int step = 0; step < IntroLetterSteps.Length; step++)
                    letterTracks[i].Add(IntroLetterSteps[step], Ui.Brush(letterSeeds[(i + step + 1) % letterSeeds.Length]).Color);
            }

            // Phase 9: 8-stripe diagonal curtain from center (8.60..9.70), hiding hero at 9.15.
            for (int i = 0; i < stripes.Count; i++)
            {
                int rank = (int)Math.Abs(i - (stripes.Count - 1) / 2.0);
                double inAt = IntroCurtain + rank * 0.05;
                double outAt = IntroCurtainSwap + rank * 0.05;
                Tween(stripes[i], "ScaleY", 0, 1, inAt, 0.40, Power3In);
                Tween(stripes[i], "ScaleY", 1, 0, outAt, 0.40, Power3Out);
            }
            Tween(logo, "Opacity", 1, 0, IntroCurtainSwap, 0.01, Power3Out);
            Tween(kicker, "Opacity", 0.85, 0, IntroCurtainSwap, 0.01, Power3Out);
            Tween(title, "Opacity", 1, 1, 0, 0, Power3Out);
            Tween(title, "Opacity", 1, 0, IntroCurtainSwap, 0.01, Power3Out);

            // Phase 10: style cards deal in with 3D flip (9.50..10.40).
            double centerCard = (styleCards.Count - 1) / 2.0;
            double slotSeconds = IntroShowSeconds / Math.Max(1, styleCards.Count);
            var slotY = new double[styleCards.Count];
            var slotScale = new double[styleCards.Count];
            var slotOpacity = new double[styleCards.Count];
            void Move(int i, double y, double scale, double opacity, double at, double duration, Func<double, double> ease)
            {
                var slot = styleCards[i].Slot;
                Tween(slot, "Y", slotY[i], y, at, duration, ease);
                Tween(slot, "Scale", slotScale[i], scale, at, duration, ease);
                Tween(slot, "Opacity", slotOpacity[i], opacity, at, duration, ease);
                (slotY[i], slotScale[i], slotOpacity[i]) = (y, scale, opacity);
            }
            for (int i = 0; i < styleCards.Count; i++)
            {
                var (slot, card, _, _, _, _) = styleCards[i];
                double at = IntroCardsIn + i * 0.12;
                double fanAngle = (i - centerCard) * 6.0;
                Tween(slot, "Y", height * 0.60, 0, at, 0.78, BackOut(1.3));
                Tween(slot, "Rotation", fanAngle * 2.2, fanAngle, at, 0.78, BackOut(1.3));
                Tween(slot, "Opacity", 0, 1, at + 0.18, 0.35, Power3Out);
                Tween(slot, "Scale", 0.92, 1, at, 0.78, BackOut(1.3));
                cardRotYTracks[i].Add((at, 0.75, 180, 0, BackOut(1.15)));
                (slotY[i], slotScale[i], slotOpacity[i]) = (0, 1, 1);
                Tween(card, "Scale", 1, 1, 0, 0, Power2Out);
            }

            // Phase 11 (10.50..22.50): each style takes the spotlight in turn and shows a new preset every second.
            for (int s = 0; s < styleCards.Count; s++)
            {
                double at = IntroShowStart + s * slotSeconds;
                for (int i = 0; i < styleCards.Count; i++)
                    Move(i, i == s ? -18 : 0, i == s ? 1.14 : 0.9, i == s ? 1 : 0.45, at, 0.35, Power3Out);
            }
            for (int i = 0; i < styleCards.Count; i++)
            {
                var look = cardLooks[i];
                for (int k = 0; k < (int)IntroShowSeconds; k++)
                {
                    if ((int)Math.Floor(k / slotSeconds) == i) look.Add(IntroShowStart + k, look.Presets[k % look.Presets.Length]);
                }
                if (i < styleCards.Count - 1) look.Add(IntroShowStart + (i + 1) * slotSeconds, look.Base);
                for (int step = 0; step < IntroChorusSteps.Length; step++)
                    look.Add(IntroChorusSteps[step], look.Presets[(2 + step * 5 + i * 3) % look.Presets.Length]);
                look.Add(IntroSettle, look.Base);
                foreach (double at in look.Events.Select(e => e.At))
                    Tween(styleCards[i].Card, "Scale", 1.07, 1, at, 0.45, Power2Out);
            }

            // Phase 12 (22.50..24.50): chorus, every card changes colour together, then returns to the user's colour.
            for (int i = 0; i < styleCards.Count; i++) Move(i, 0, 1, 1, IntroChorusSteps[0], 0.35, Power3Out);

            // Phase 13 (24.60): the active style rises with its ring and halo; Phase 14 (25.40): cards sweep up.
            for (int i = 0; i < styleCards.Count; i++)
            {
                var (_, _, accentBorder, halo, _, id) = styleCards[i];
                bool isHighlighted = id == highlighted;
                Move(i, isHighlighted ? -24 : 0, isHighlighted ? 1.12 : 0.94, isHighlighted ? 1 : 0.7, IntroHighlight, 0.45, Power3Out);
                if (isHighlighted)
                {
                    Tween(accentBorder, "Opacity", 0, 1, IntroHighlight, 0.38, Power3Out);
                    Tween(halo, "Opacity", 0, 0.6, IntroHighlight, 0.45, Power3Out);
                    Tween(halo, "Opacity", 0.6, 0, IntroCardsExit + i * 0.05, 0.35, Power2In);
                }
                Move(i, -80, slotScale[i], 0, IntroCardsExit + i * 0.05, 0.40, Power2In);
            }

            // Phase 15: news items slide in (25.90), then their colours change every second (26.9, 27.9, 28.9).
            for (int i = 0; i < newsCards.Count; i++)
            {
                var (card, dot, accentBar) = newsCards[i];
                double at = IntroFeatures + i * 0.18;
                Tween(card, "X", -40, 0, at, 0.55, Power3Out);
                Tween(card, "Opacity", 0, 1, at, 0.55, Power3Out);
                Tween(accentBar, "ScaleY", 0, 1, at + 0.08, 0.48, Power3Out);
                Tween(dot, "Opacity", 0, 1, at + 0.15, 0.18, Power3Out);
                Tween(dot, "Scale", 0, 1, at + 0.15, 0.48, BackOut(3.0));
                for (int step = 0; step < IntroFeatureSteps.Length; step++)
                {
                    bool last = step == IntroFeatureSteps.Length - 1;
                    newsTracks[i].Add(IntroFeatureSteps[step], last ? newsTracks[i].Base : spectrumColors[(i * 4 + step * 3 + 3) % spectrumColors.Length]);
                    Tween(dot, "Scale", 1.25, 1, IntroFeatureSteps[step], 0.45, Power2Out);
                }
            }

            // Phase 16 & 17: Explorar CTA enters (27.20) + credit enters (28.80); interactive at 29.50, end at 30.
            Tween(exploreWrap, "Y", 20, 0, IntroCta, 0.55, BackOut(2.0));
            Tween(exploreWrap, "Scale", 0.9, 1, IntroCta, 0.55, BackOut(2.0));
            Tween(exploreWrap, "Opacity", 0, 1, IntroCta, 0.35, Power3Out);
            Tween(credit, "Y", 8, 0, IntroCredit, 0.50, Power3Out);
            Tween(credit, "Opacity", 0, 1, IntroCredit, 0.50, Power3Out);

            Apply(0);
            clock.Start();
            Microsoft.UI.Xaml.Media.CompositionTarget.Rendering += rendering;
            skip.Focus(FocusState.Programmatic);
        };

        root.Children.Add(overlay);
        return done.Task;
    }

    // --- 30 s schedule (seconds), the same on web and Android ----------------------------------------------------
    private static readonly double[] IntroLetterSteps = [6.0, 7.0, 8.0];
    private const double IntroCurtain = 8.60;
    private const double IntroCurtainSwap = IntroCurtain + 0.55;
    private const double IntroCardsIn = 9.50;
    private const double IntroShowStart = 10.50;
    private const double IntroShowSeconds = 12; // one preset per second across every style
    private static readonly double[] IntroChorusSteps = [22.5, 23.5];
    private const double IntroSettle = 24.50;
    private const double IntroHighlight = 24.60;
    private const double IntroCardsExit = 25.40;
    private const double IntroFeatures = 25.90;
    private static readonly double[] IntroFeatureSteps = [26.9, 27.9, 28.9];
    private const double IntroCta = 27.20;
    private const double IntroCtaBurst = 27.75;
    private const double IntroCtaSheen = 28.30;
    private const double IntroCredit = 28.80;
    private const double IntroInteractive = 29.50;
    private const double IntroEnd = 30.0;
    private const double IntroColorFade = 0.4;

    private static double IntroFade(double at, double t) => -(Math.Cos(Math.PI * Math.Clamp((t - at) / IntroColorFade, 0, 1)) - 1) / 2;

    private static global::Windows.UI.Color IntroMix(global::Windows.UI.Color a, global::Windows.UI.Color b, double p)
    {
        static byte Lerp(byte x, byte y, double q) => (byte)Math.Round(x + (y - x) * q);
        return global::Windows.UI.Color.FromArgb(Lerp(a.A, b.A, p), Lerp(a.R, b.R, p), Lerp(a.G, b.G, p), Lerp(a.B, b.B, p));
    }

    /// <summary>A colour that changes at fixed times, cross-fading from the previous value.</summary>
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

    private sealed record IntroCardColors(global::Windows.UI.Color Accent, global::Windows.UI.Color Bg, global::Windows.UI.Color Text, global::Windows.UI.Color Border, string Label);

    /// <summary>Colours of one style card over time and the brushes they are written to.</summary>
    private sealed class IntroCardLook(IntroCardColors baseColors, IntroCardColors[] presets, LinearGradientBrush gradient, SolidColorBrush text, SolidColorBrush border, SolidColorBrush accent, RadialGradientBrush halo, TextBlock label)
    {
        private readonly List<(double At, IntroCardColors Colors)> events = [];
        public IntroCardColors Base { get; } = baseColors;
        public IntroCardColors[] Presets { get; } = presets;
        public IReadOnlyList<(double At, IntroCardColors Colors)> Events => events;
        public void Add(double at, IntroCardColors colors) { events.Add((at, colors)); events.Sort((x, y) => x.At.CompareTo(y.At)); }

        public void Apply(double t)
        {
            int current = -1;
            for (int i = 0; i < events.Count; i++) if (events[i].At <= t) current = i;
            var to = current < 0 ? Base : events[current].Colors;
            var from = current > 0 ? events[current - 1].Colors : Base;
            double p = current < 0 ? 1 : IntroFade(events[current].At, t);
            var accentColor = IntroMix(from.Accent, to.Accent, p);
            gradient.GradientStops[0].Color = accentColor;
            gradient.GradientStops[1].Color = IntroMix(from.Bg, to.Bg, p);
            text.Color = IntroMix(from.Text, to.Text, p);
            border.Color = IntroMix(from.Border, to.Border, p);
            accent.Color = accentColor;
            halo.GradientStops[0].Color = global::Windows.UI.Color.FromArgb(190, accentColor.R, accentColor.G, accentColor.B);
            halo.GradientStops[1].Color = global::Windows.UI.Color.FromArgb(0, accentColor.R, accentColor.G, accentColor.B);
            if (label.Text != to.Label) label.Text = to.Label;
        }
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
        foreach (double at in new[] { 1.7, 4.3, 5.4, 6.2, 7.2, 9.0, 10.2, 11.0, 12.3, 15.2, 19.3, 22.8, 23.8, 25.0, 26.5, 27.3, 28.2, 29.9 })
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
