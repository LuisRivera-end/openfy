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
    private Task PlayColorfulIntroAsync(ReleaseNote release)
    {
        var done = new TaskCompletionSource();
        if (!MotionUi.RichMotion || root.XamlRoot == null) { done.SetResult(); return done.Task; }

        var compositor = ElementCompositionPreview.GetElementVisual(root).Compositor;
        var power3 = compositor.CreateCubicBezierEasingFunction(new(0.215f, 0.61f), new(0.355f, 1f));
        var back = compositor.CreateCubicBezierEasingFunction(new(0.34f, 1.56f), new(0.64f, 1f));
        var inOut = compositor.CreateCubicBezierEasingFunction(new(0.645f, 0.045f), new(0.355f, 1f));
        var easeIn = compositor.CreateCubicBezierEasingFunction(new(0.55f, 0.055f), new(0.675f, 0.19f));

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

        bool closed = false;
        void Close()
        {
            if (closed) return;
            closed = true;
            root.Children.Remove(overlay);
            done.TrySetResult();
        }
        explore.Click += (_, _) => Close();
        skip.Click += (_, _) => Close();
        overlay.Tapped += (_, args) => { if (args.OriginalSource is not Button) Close(); };
        overlay.KeyDown += (_, args) => { if (args.Key is global::Windows.System.VirtualKey.Escape or global::Windows.System.VirtualKey.Enter) { args.Handled = true; Close(); } };

        // --- choreography (seconds, matching the PWA timeline) -------------------------------------------------------
        Visual V(UIElement element) => ElementCompositionPreview.GetElementVisual(element);
        void Prepare(FrameworkElement element)
        {
            ElementCompositionPreview.SetIsTranslationEnabled(element, true);
            void Center() => V(element).CenterPoint = new((float)element.ActualWidth / 2, (float)element.ActualHeight / 2, 0);
            element.SizeChanged += (_, _) => Center();
            Center();
        }
        void Scalar(UIElement element, string property, float from, float to, double start, double duration, CompositionEasingFunction ease)
        {
            var animation = compositor.CreateScalarKeyFrameAnimation();
            animation.InsertKeyFrame(0, from); animation.InsertKeyFrame(1, to, ease);
            animation.DelayTime = TimeSpan.FromSeconds(start); animation.Duration = TimeSpan.FromSeconds(duration);
            animation.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
            V(element).StartAnimation(property, animation);
        }
        void Translate(UIElement element, Vector3 from, Vector3 to, double start, double duration, CompositionEasingFunction ease)
        {
            var animation = compositor.CreateVector3KeyFrameAnimation();
            animation.InsertKeyFrame(0, from); animation.InsertKeyFrame(1, to, ease);
            animation.DelayTime = TimeSpan.FromSeconds(start); animation.Duration = TimeSpan.FromSeconds(duration);
            animation.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
            V(element).StartAnimation("Translation", animation);
        }
        void Scale(UIElement element, float from, float to, double start, double duration, CompositionEasingFunction ease)
        {
            var animation = compositor.CreateVector3KeyFrameAnimation();
            animation.InsertKeyFrame(0, new(from, from, 1)); animation.InsertKeyFrame(1, new(to, to, 1), ease);
            animation.DelayTime = TimeSpan.FromSeconds(start); animation.Duration = TimeSpan.FromSeconds(duration);
            animation.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
            V(element).StartAnimation("Scale", animation);
        }

        overlay.Loaded += (_, _) =>
        {
            foreach (var element in new FrameworkElement[] { logo, kicker, title, styleRow, news, explore }.Concat(letters).Concat(blobElements).Concat(stripes).Concat(styleCards.Select(c => c.Card)).Concat(newsCards))
                Prepare(element);
            float height = (float)Math.Max(root.ActualHeight, 600);

            // 1. Logo spins in with a bounce while the blobs fade in and drift.
            Scale(logo, 0, 1, 0, 0.9, back); Scalar(logo, "RotationAngleInDegrees", -180, 0, 0, 0.9, back);
            for (int i = 0; i < blobElements.Count; i++)
            {
                Scalar(blobElements[i], "Opacity", 0, 1, 0.2, 1.4, power3);
                Translate(blobElements[i], Vector3.Zero, new(i % 2 == 0 ? 90 : -90, i < 2 ? 70 : -70, 0), 0.2, 11, inOut);
            }
            // 2. Logo rises, lettering enters letter by letter, then each letter takes a preset colour.
            Translate(logo, Vector3.Zero, new(0, -height * 0.28f, 0), 1.9, 0.7, inOut); Scale(logo, 1, 0.45f, 1.9, 0.7, inOut);
            for (int i = 0; i < letters.Count; i++)
            {
                Translate(letters[i], new(0, 80, 0), Vector3.Zero, 2.3 + i * 0.06, 0.6, back);
                Scalar(letters[i], "Opacity", 0, 1, 2.3 + i * 0.06, 0.6, power3);
                var paint = new ColorAnimation { To = Ui.Brush(spectrum[(i * 3) % spectrum.Length]).Color, BeginTime = TimeSpan.FromSeconds(3.4 + i * 0.08), Duration = TimeSpan.FromSeconds(0.35) };
                Storyboard.SetTarget(paint, letters[i].Foreground); Storyboard.SetTargetProperty(paint, "Color");
                var board = new Storyboard(); board.Children.Add(paint); board.Begin();
            }
            Scalar(kicker, "Opacity", 0, 0.85f, 2.8, 0.5, power3);
            // 3. Colour wipe: stripes grow from the bottom, the intro text leaves underneath, stripes shrink to the top.
            for (int i = 0; i < stripes.Count; i++)
            {
                var visual = V(stripes[i]);
                visual.CenterPoint = new(0, (float)root.ActualHeight, 0);
                var grow = compositor.CreateVector3KeyFrameAnimation();
                grow.InsertKeyFrame(0, new(1, 0, 1)); grow.InsertKeyFrame(0.45f, new(1, 1, 1), easeIn); grow.InsertKeyFrame(0.55f, new(1, 1, 1)); grow.InsertKeyFrame(1, new(1, 0, 1), power3);
                grow.DelayTime = TimeSpan.FromSeconds(4.6 + i * 0.07); grow.Duration = TimeSpan.FromSeconds(1.1);
                grow.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
                visual.StartAnimation("Scale", grow);
                // Shrink towards the top: move the pivot at the midpoint of the wipe.
                var pivot = compositor.CreateVector3KeyFrameAnimation();
                pivot.InsertKeyFrame(0, new(0, (float)root.ActualHeight, 0)); pivot.InsertKeyFrame(0.5f, new(0, (float)root.ActualHeight, 0)); pivot.InsertKeyFrame(0.51f, Vector3.Zero); pivot.InsertKeyFrame(1, Vector3.Zero);
                pivot.DelayTime = grow.DelayTime; pivot.Duration = grow.Duration; pivot.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
                visual.StartAnimation("CenterPoint", pivot);
            }
            foreach (var element in new UIElement[] { logo, kicker, title }) Scalar(element, "Opacity", 1, 0, 5.2, 0.05, power3);
            // 4. The coloured style cards fan in, the active style stands out, then they leave.
            for (int i = 0; i < styleCards.Count; i++)
            {
                var card = styleCards[i].Card;
                double at = 6.0 + i * 0.1;
                Translate(card, new(0, 120, 0), Vector3.Zero, at, 0.8, back);
                Scalar(card, "Opacity", 0, 1, at, 0.5, power3);
                Scalar(card, "RotationAngleInDegrees", (float)((i - (styleCards.Count - 1) / 2.0) * 8), 0, at, 0.8, back);
                Scale(card, 1, styleCards[i].Id == highlighted ? 1.12f : 0.92f, 7.6, 0.4, power3);
                Translate(card, Vector3.Zero, new(0, -60, 0), 8.5 + i * 0.06, 0.5, easeIn);
                Scalar(card, "Opacity", 1, 0, 8.5 + i * 0.06, 0.5, easeIn);
            }
            // 5. The new items enter with a stagger and «Explorar» appears.
            for (int i = 0; i < newsCards.Count; i++)
            {
                Translate(newsCards[i], new(-40, 0, 0), Vector3.Zero, 9.2 + i * 0.15, 0.6, power3);
                Scalar(newsCards[i], "Opacity", 0, 1, 9.2 + i * 0.15, 0.6, power3);
            }
            Translate(explore, new(0, 20, 0), Vector3.Zero, 9.9 + newsCards.Count * 0.15, 0.5, back);
            Scalar(explore, "Opacity", 0, 1, 9.9 + newsCards.Count * 0.15, 0.5, power3);
            Scalar(credit, "Opacity", 0, 1, 10.4 + newsCards.Count * 0.15, 0.5, power3);
            skip.Focus(FocusState.Programmatic);
        };

        root.Children.Add(overlay);
        return done.Task;
    }
}
