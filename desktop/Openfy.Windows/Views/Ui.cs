using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Data;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Shapes;
using Openfy.Windows.ViewModels;
using Openfy.Core;

namespace Openfy.Windows.Views;

public static partial class Ui
{
    /// <summary>The active theme palette; every theme colour in the views reads from here.</summary>
    public static ThemePalette P => ThemePalette.Current;
    /// <summary>A theme other than Clásico is active: its atmosphere and accent timeline apply.</summary>
    public static bool Themed => ThemeStartup.Theme != Themes.ClassicId;
    /// <summary>The active theme uses a liquid glass surface (Clásico or Lila Glass): glass/acrylic brushes and glass borders apply.</summary>
    public static bool IsLiquid => Themes.IsLiquid(ThemeStartup.Theme);
    /// <summary>Lila Glass is active.</summary>
    public static bool IsGlass => ThemeStartup.Theme == "glass";
    /// <summary>Lila Clay (opaque claymorphic surface) is active.</summary>
    public static bool IsClay => Themes.IsClay(ThemeStartup.Theme);
    /// <summary>Lila Minimal (flat, opaque, hairline surface) is active: no atmosphere, glass, shadows or blur.</summary>
    public static bool IsMinimal => Themes.IsMinimal(ThemeStartup.Theme);
    /// <summary>Active palette differs from App.xaml's compiled Clásico Dark baseline (Clásico Light, Lila Glass Dark/Light, Lila Clay Dark/Light).</summary>
    public static bool CustomPalette => P != ThemePalette.Classic;
    public static SolidColorBrush Brush(byte r, byte g, byte b) => new(global::Windows.UI.Color.FromArgb(255, r, g, b));
    public static SolidColorBrush Brush(string hex)
    {
        hex = hex.TrimStart('#');
        byte alpha = hex.Length == 8 ? Convert.ToByte(hex[6..8], 16) : (byte)255;
        return new(global::Windows.UI.Color.FromArgb(alpha, Convert.ToByte(hex[..2], 16), Convert.ToByte(hex[2..4], 16), Convert.ToByte(hex[4..6], 16)));
    }
    /// <summary>Converts "#RRGGBB" or "#RRGGBBAA" into XAML's "#AARRGGBB" for templates parsed at runtime.</summary>
    public static string Xaml(string hex) { hex = hex.TrimStart('#'); return hex.Length == 8 ? $"#{hex[6..8]}{hex[..6]}" : "#" + hex; }
    public static LinearGradientBrush Gradient(string start, string end) => new()
    {
        StartPoint = new(0, 0), EndPoint = new(1, 1),
        GradientStops = { new() { Color = Brush(start).Color, Offset = 0 }, new() { Color = Brush(end).Color, Offset = 1 } }
    };
    public static AcrylicBrush Glass(string tint = "#18181B", double opacity = .84) => new()
    {
        TintColor = Brush(tint).Color, TintOpacity = opacity, TintLuminosityOpacity = .9,
        FallbackColor = Brush(tint).Color
    };
    // The web client uses "Segoe UI Variable" with font-optical-sizing:auto, so Chromium picks the
    // Small/Text/Display cut from the rendered size. Mirror that here instead of pinning the Text cut everywhere.
    private static readonly FontFamily SmallFont = new("Segoe UI Variable Small");
    private static readonly FontFamily TextFont = new("Segoe UI Variable Text");
    private static readonly FontFamily DisplayFont = new("Segoe UI Variable Display");
    private static readonly FontFamily ClayDisplayFont = new("ms-appx:///Assets/Fonts/Rubik-wght.ttf#Rubik");
    public static FontFamily FontForSize(double size)
    {
        if (ThemeStartup.CustomFont is { } custom) return custom;
        return size >= 20 ? DisplayFont : size < 12 ? SmallFont : TextFont;
    }
    public static TextBlock Heading(string text, double size)
    {
        var block = Text(text, size, bold: true);
        ApplyHeadingFont(block, size);
        return block;
    }
    internal static void ApplyHeadingFont(TextBlock block, double size)
    {
        if (!IsClay && block.FontFamily.Source != ClayDisplayFont.Source) return;
        block.FontFamily = IsClay && ThemeStartup.CustomFont == null && ThemeStartup.FontChoice == BrandingCatalog.DefaultFont
            ? ClayDisplayFont : FontForSize(size);
    }
    // Helpers take an optional palette: the player windows pass a fixed one, because they draw over artwork in every theme.
    public static TextBlock Text(string text, double size = 14, bool bold = false, ThemePalette? palette = null) => new()
    {
        Text = text, FontSize = size, FontFamily = FontForSize(size),
        FontWeight = bold ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal,
        // Large headings are tightened as on the web (-0.035em at display sizes).
        CharacterSpacing = size >= 28 ? -35 : size >= 20 ? -20 : 0,
        TextWrapping = TextWrapping.Wrap, Foreground = Brush((palette ?? P).Text)
    };
    public static TextBlock Muted(string text, double size = 13, ThemePalette? palette = null) { var result = Text(text, size, palette: palette); result.Foreground = Brush((palette ?? P).TextMuted); return result; }
    public static Button Button(string label, Action action, string? name = null, ThemePalette? palette = null, bool choice = false)
    {
        var p = palette ?? P;
        bool clay = IsClay && palette == null;
        byte borderAlpha = p.Overlay != "#FFFFFF" ? (byte)0x1A : (byte)0x10;
        Button button = clay && choice ? new ClayVisuals.ClayChoice() : new Button();
        button.Content = label;
        button.CornerRadius = new(24);
        button.MinHeight = 44;
        button.FontSize = 13;
        button.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        button.Foreground = Brush(p.Text);
        button.Background = Brush(ThemePalette.WithAlpha(p.Overlay, 0x0B));
        button.BorderBrush = Brush(ThemePalette.WithAlpha(p.Overlay, borderAlpha));
        button.BorderThickness = new(1);
        button.VerticalAlignment = VerticalAlignment.Center;
        button.Padding = new(20, 8, 20, 8);
        if (clay) ClayVisuals.StyleButton(button);
        if (IsMinimal && palette == null) MinimalVisuals.Outline(button);
        RoutedEventHandler handler = (_, _) => action();
        AutomationProperties.SetName(button, name ?? label); button.Click += handler;
        OnRelease(button, () => button.Click -= handler);
        if (!IsMinimal) MotionUi.AttachTactile(button, TactileKind.Button);
        return button;
    }
    public static Button PrimaryButton(string label, Action action)
    {
        var button = Button(label, action);
        if (IsMinimal) { MinimalVisuals.Play(button, P); return button; }
        button.Background = Brush(P.Accent); button.Foreground = Brush(P.OnAccent); button.BorderThickness = new(0);
        button.Resources["ButtonBackgroundPointerOver"] = Brush(P.AccentHover); button.Resources["ButtonForegroundPointerOver"] = Brush(P.OnAccent);
        button.Resources["ButtonBackgroundPressed"] = Brush(P.AccentPressed); button.Resources["ButtonForegroundPressed"] = Brush(P.OnAccent);
        if (IsClay) ClayVisuals.StyleButton(button, accent: true);
        MotionUi.AttachTactile(button, TactileKind.Primary);
        return button;
    }
    public static FrameworkElement Icon(string name, double size = 20, ThemePalette? palette = null)
    {
        var stroke = (palette ?? P).TextMuted;
        var canvas = new Canvas { Width = 24, Height = 24 };
        foreach (string data in IconPaths.GetValueOrDefault(name, IconPaths["music"]))
        {
            var path = (Microsoft.UI.Xaml.Shapes.Path)XamlReader.Load("<Path xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\" Data=\"" + data + "\" />");
            path.Stroke = Brush(stroke); path.StrokeThickness = 1.8; path.StrokeStartLineCap = PenLineCap.Round; path.StrokeEndLineCap = PenLineCap.Round; path.StrokeLineJoin = PenLineJoin.Round;
            // Solid transport glyphs keep the stroke too, so their corners stay as round as the outline icons.
            if (SolidIcons.Contains(name)) { path.Fill = path.Stroke; path.Tag = Solid; }
            canvas.Children.Add(path);
        }
        return new Viewbox { Child = canvas, Width = size, Height = size, IsHitTestVisible = false };
    }
    public static Button IconButton(string icon, string label, Action action, double size = 36, ThemePalette? palette = null)
    {
        var p = palette ?? P;
        var button = Button(label, action, label, p); button.Width = size; button.Height = size; button.MinHeight = size; button.MinWidth = size; button.Padding = new(0); button.CornerRadius = new(size / 2); button.Background = Brush(ThemePalette.WithAlpha(p.Overlay, 0)); button.Foreground = Brush(p.TextMuted); button.BorderThickness = new(0); SetIcon(button, icon);
        if (IsMinimal && palette == null) MinimalVisuals.Flat(button);
        ToolTipService.SetToolTip(button, label); return button;
    }
    public static Button PlayButton(Action action, double size = 44, bool green = false, ThemePalette? palette = null)
    {
        var p = palette ?? P;
        var button = IconButton("play", "Reproducir", action, size, p); button.Background = Brush(green ? p.Accent : p.Text); button.Foreground = Brush(green ? p.OnAccent : p.OnText);
        button.Resources["ButtonBackgroundPointerOver"] = Brush(green ? p.AccentHover : p.TextStrong); button.Resources["ButtonForegroundPointerOver"] = Brush(green ? p.OnAccent : p.OnText);
        button.Resources["ButtonBackgroundPressed"] = Brush(green ? p.AccentPressed : p.TextSoft); button.Resources["ButtonForegroundPressed"] = Brush(green ? p.OnAccent : p.OnText);
        SetIcon(button, "play", size > 50 ? 28 : 22);
        if (IsMinimal && palette == null) { MinimalVisuals.Play(button, P); return button; }
        MotionUi.AttachTactile(button, TactileKind.Primary);
        return button;
    }
    private const string Solid = "solid";
    private static readonly HashSet<string> ToggleIcons = ["shuffle", "shuffleSmart", "repeat", "repeatOne"];
    public static void SetIcon(Button button, string name, double size = 20)
    {
        string? previous = button.Tag as string;
        bool indicated = previous != null && ToggleIcons.Contains(previous) && button.Content is Grid { Tag: true };
        button.Tag = name; FrameworkElement icon = Icon(name, size);
        button.Content = ToggleIcons.Contains(name) ? Indicated(icon, indicated) : icon;
        ColorIcon(button.Content as DependencyObject, button.Foreground);
        if ((previous == "play" && name == "pause") || (previous == "pause" && name == "play"))
            MotionUi.MorphSwap(icon);
    }
    // Shuffle and repeat also mark their state with a dot under the glyph, as on the web, so it does not rely on colour alone.
    private static Grid Indicated(FrameworkElement icon, bool active)
    {
        var dot = new Ellipse { Width = 4, Height = 4, StrokeThickness = 0, Tag = Solid, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom, RenderTransform = new TranslateTransform { Y = 5 }, Visibility = active ? Visibility.Visible : Visibility.Collapsed };
        return new Grid { Tag = active, IsHitTestVisible = false, Padding = new Thickness(0, 6, 0, 6), Children = { icon, dot } };
    }
    public static void Tint(FrameworkElement icon, Microsoft.UI.Xaml.Media.Brush brush) => ColorIcon(icon, brush);
    private static void ColorIcon(DependencyObject? element, Microsoft.UI.Xaml.Media.Brush brush)
    {
        if (element == null) return;
        if (element is Shape shape) { shape.Stroke = brush; if (shape.Tag is Solid) shape.Fill = brush; }
        if (element is Viewbox box) ColorIcon(box.Child, brush);
        else if (element is Panel panel) foreach (var child in panel.Children) ColorIcon(child, brush);
    }
    public static void SetActive(Button button, bool active, ThemePalette? palette = null)
    {
        var p = palette ?? P;
        button.Foreground = Brush(active ? p.Accent : p.TextMuted); ColorIcon(button.Content as DependencyObject, button.Foreground);
        if (button.Tag is string icon && ToggleIcons.Contains(icon) && button.Content is Grid { Children.Count: 2 } indicated && indicated.Children[1] is Ellipse dot)
        {
            bool becameActive = active && dot.Visibility != Visibility.Visible;
            indicated.Tag = active; dot.Visibility = active ? Visibility.Visible : Visibility.Collapsed;
            if (becameActive && dot.IsLoaded) MotionUi.Pulse(dot, peakScale: 1.35f, damping: 0.52f, periodMs: 48);
        }
        if (button.Tag is "heart" && button.Content is Viewbox box && box.Child is Panel shapes)
        {
            bool wasFilled = shapes.Children.OfType<Shape>().Any(shape => shape.Fill != null);
            foreach (var shape in shapes.Children.OfType<Shape>()) shape.Fill = active ? button.Foreground : null;
            if (active && !wasFilled && box.IsLoaded) MotionUi.Pulse(box, peakScale: 1.26f, damping: 0.52f, periodMs: 48);
        }
    }
    public static Button AsyncButton(string label, MainViewModel model, Func<Task> action, string? name = null) => Button(label, () => _ = model.RunAsync(action), name);
    public static void KeyboardSeek(Slider slider, Action hold, Action commit)
    {
        AutomationProperties.SetName(slider, "Posición de reproducción");
        static bool Seeking(global::Windows.System.VirtualKey key) => key is global::Windows.System.VirtualKey.Left or global::Windows.System.VirtualKey.Right or global::Windows.System.VirtualKey.Home or global::Windows.System.VirtualKey.End;
        // The slider handles these keys itself, so listen to handled events too.
        Microsoft.UI.Xaml.Input.KeyEventHandler down = (_, args) => { if (Seeking(args.Key)) hold(); };
        Microsoft.UI.Xaml.Input.KeyEventHandler up = (_, args) => { if (Seeking(args.Key)) commit(); };
        slider.AddHandler(UIElement.KeyDownEvent, down, true); slider.AddHandler(UIElement.KeyUpEvent, up, true);
        OnRelease(slider, () => { slider.RemoveHandler(UIElement.KeyDownEvent, down); slider.RemoveHandler(UIElement.KeyUpEvent, up); });
    }
    public static void Bind(FrameworkElement element, DependencyProperty property, object source, string path, BindingMode mode = BindingMode.OneWay)
    { element.SetBinding(property, new Binding { Source = source, Path = new PropertyPath(path), Mode = mode }); OnRelease(element, () => element.ClearValue(property)); }
    // Stored on the XAML element itself (not a ConditionalWeakTable): CsWinRT can collect a local control's
    // managed wrapper while the native element stays in the tree, and later hand out a fresh wrapper that
    // would miss the table entry during ReleaseTree.
    private static readonly DependencyProperty ReleasesProperty = DependencyProperty.RegisterAttached(
        "OpenfyReleases", typeof(object), typeof(Ui), new PropertyMetadata(null));
    public static void OnRelease(FrameworkElement element, Action release)
    {
        if (element.GetValue(ReleasesProperty) is not List<Action> callbacks)
        {
            callbacks = [];
            element.SetValue(ReleasesProperty, callbacks);
        }
        callbacks.Add(release);
    }
    /// <summary>
    /// Sets Opacity, fading over <paramref name="fadeMilliseconds"/> through an implicit transition that is never left armed.
    /// WinUI reads OpacityTransition only when Opacity is set; a transition left on an element lets the composition batch
    /// completion restart an animation re-entrantly, which crashed dcompi while skipping songs in Big Picture (2026-12-08/10 dumps).
    /// </summary>
    public static void SetOpacity(UIElement element, double value, int fadeMilliseconds = 0)
    {
        if (fadeMilliseconds <= 0) { element.OpacityTransition = null; element.Opacity = value; return; }
        element.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(fadeMilliseconds) };
        element.Opacity = value;
        element.OpacityTransition = null;
    }
    public static void ReleaseTree(DependencyObject element, bool permanent = false) => ReleaseTree(element, [], permanent);
    private static void ReleaseTree(DependencyObject? element, HashSet<DependencyObject> visited, bool permanent)
    {
        if (element == null || !visited.Add(element)) return;
        for (int i = VisualTreeHelper.GetChildrenCount(element) - 1; i >= 0; i--) ReleaseTree(VisualTreeHelper.GetChild(element, i), visited, permanent);
        switch (element)
        {
            case Panel panel:
                for (int i = panel.Children.Count - 1; i >= 0; i--) ReleaseTree(panel.Children[i], visited, permanent);
                break;
            case Border border:
                ReleaseTree(border.Child, visited, permanent);
                break;
            case ScrollViewer viewer:
                ReleaseTree(viewer.Content as DependencyObject, visited, permanent);
                break;
            case Viewbox viewbox:
                ReleaseTree(viewbox.Child, visited, permanent);
                break;
            case ContentControl content:
                ReleaseTree(content.Content as DependencyObject, visited, permanent);
                break;
            case ContentPresenter presenter:
                ReleaseTree(presenter.Content as DependencyObject, visited, permanent);
                break;
        }
        if (element is ListViewBase list)
        {
            list.ItemsSource = null;
            if (permanent) { ReleaseTree(list.Header as DependencyObject, visited, true); list.Header = null; }
        }
        if (element is FrameworkElement control)
        {
            Appearance.Release(control);
            MotionUi.Release(control);
            if (control.GetValue(ReleasesProperty) is List<Action> callbacks)
            {
                control.ClearValue(ReleasesProperty);
                foreach (var release in callbacks) release();
            }
            if (permanent)
            {
                StateBrushes.Release(control);
                if (control is TrackLink link) link.Release();
                if (control is TrackArtwork artwork) artwork.Release();
                if (control is Button button && button.Flyout != null)
                {
                    if (button.Flyout is Flyout flyout) ReleaseTree(flyout.Content as DependencyObject, visited, true);
                    button.Flyout = null;
                }
                if (control.ContextFlyout != null) control.ContextFlyout = null;
            }
        }
    }
    /// <summary>Breaks native XAML resource and tree references on a root that is already detached from the window.</summary>
    public static void ClearDetached(DependencyObject? root)
    {
        if (root == null) return;
        var visited = new HashSet<DependencyObject>();
        var stack = new Stack<DependencyObject>();
        stack.Push(root);
        while (stack.Count > 0)
        {
            var current = stack.Pop();
            if (!visited.Add(current)) continue;
            switch (current)
            {
                case Panel panel:
                    foreach (var child in panel.Children) stack.Push(child);
                    panel.Children.Clear();
                    break;
                case Border border:
                    if (border.Child != null) { stack.Push(border.Child); border.Child = null; }
                    border.Background = null;
                    border.BorderBrush = null;
                    break;
                case ScrollViewer viewer:
                    if (viewer.Content is DependencyObject content) { stack.Push(content); viewer.Content = null; }
                    break;
                case Viewbox viewbox:
                    if (viewbox.Child != null) { stack.Push(viewbox.Child); viewbox.Child = null; }
                    break;
                case ContentControl control:
                    if (control.Content is DependencyObject inner) { stack.Push(inner); control.Content = null; }
                    break;
            }
            if (current is FrameworkElement element && element.Resources.Count > 0)
                element.Resources.Clear();
        }
    }
    public static Image Image(double size) => new() { Width = size, Height = size, Stretch = Stretch.UniformToFill };
    private static readonly Dictionary<string, (BitmapImage Bitmap, long Stamp)> bitmaps = [];
    internal static int BitmapCacheCount => bitmaps.Count;
    internal static void ClearBitmapCache() => bitmaps.Clear();
    /// <summary>
    /// Decodes at the width UniformToFill actually needs: a box filled by its height needs
    /// height × aspect pixels of width. Callers that know the box and the prepared source
    /// size pass them; a layout pass that has not happened yet must not decide resolution.
    /// </summary>
    public static bool Cover(Image image, string path, double boxWidth = 0, double boxHeight = 0, int sourceWidth = 0, int sourceHeight = 0)
    {
        if (string.IsNullOrEmpty(path)) { image.Source = null; return false; }
        try {
            if (boxWidth <= 0) boxWidth = double.IsFinite(image.Width) ? image.Width : image.ActualWidth;
            if (boxHeight <= 0) boxHeight = double.IsFinite(image.Height) ? image.Height : image.ActualHeight;
            double aspect = sourceWidth > 0 && sourceHeight > 0 ? (double)sourceWidth / sourceHeight : 1;
            double visible = Math.Max(128, Math.Max(boxWidth, boxHeight * aspect));
            double pixels = visible * (image.XamlRoot?.RasterizationScale ?? 1.5);
            int decode = (int)Math.Ceiling(pixels / 128) * 128;
            if (sourceWidth > 0) decode = Math.Min(decode, sourceWidth);
            string key = path + ":" + decode;
            if (!bitmaps.TryGetValue(key, out var cached)) {
                cached = (new BitmapImage { DecodePixelWidth = decode, UriSource = new Uri(path) }, Environment.TickCount64);
                bitmaps[key] = cached;
                long bytes = bitmaps.Values.Sum(item => (long)Math.Max(1, item.Bitmap.DecodePixelWidth) * Math.Max(1, item.Bitmap.DecodePixelWidth) * 4);
                foreach (var old in bitmaps.OrderBy(pair => pair.Value.Stamp).ToArray()) {
                    if (bytes <= 64 * 1024 * 1024) break;
                    if (old.Key == key) continue;
                    bytes -= (long)old.Value.Bitmap.DecodePixelWidth * old.Value.Bitmap.DecodePixelWidth * 4; bitmaps.Remove(old.Key);
                }
            }
            bitmaps[key] = (cached.Bitmap, Environment.TickCount64);
            bool alreadyDecoded = cached.Bitmap.PixelWidth > 0;
            if (alreadyDecoded || !MotionUi.RichMotion)
            {
                if (MotionUi.GetAttachment(image) != null) MotionUi.SetOpacity(image, 1f, durationMs: 0, requireRich: false);
            }
            else
            {
                var att = MotionUi.GetOrCreate(image);
                var visual = MotionUi.EnsureVisual(image, att);
                visual.StopAnimation("Opacity");
                visual.Opacity = 0f;
                RoutedEventHandler? opened = null;
                ExceptionRoutedEventHandler? failed = null;
                void Cleanup()
                {
                    if (opened != null) { image.ImageOpened -= opened; opened = null; }
                    if (failed != null) { image.ImageFailed -= failed; failed = null; }
                }
                opened = (_, _) => { Cleanup(); MotionUi.SetOpacity(image, 1f, durationMs: 160, requireRich: true); };
                failed = (_, _) => { Cleanup(); MotionUi.SetOpacity(image, 1f, durationMs: 0, requireRich: false); };
                image.ImageOpened += opened;
                image.ImageFailed += failed;
                att.DetachCallbacks.Add(Cleanup);
            }
            image.Source = cached.Bitmap;
            if (alreadyDecoded && image.Parent is Grid grid)
                foreach (var placeholder in grid.Children.OfType<TextBlock>()) placeholder.Visibility = Visibility.Collapsed;
            return alreadyDecoded;
        } catch (Exception error) { SessionLog.Write("artwork.assign", "failed", path, error: error); return false; }
    }
    /// <summary>Horizontal icon/text/control row. Every child shares the row's centre line, so a 20 px icon and 14 px text align optically.</summary>
    public static StackPanel Row(params UIElement[] items)
    {
        var row = new CenteredRow { Orientation = Orientation.Horizontal, Spacing = 8 };
        foreach (var item in items) row.Children.Add(item);
        return row;
    }
    /// <summary>Also centres children added after creation (rows are often filled incrementally).</summary>
    private sealed partial class CenteredRow : StackPanel
    {
        protected override global::Windows.Foundation.Size MeasureOverride(global::Windows.Foundation.Size availableSize)
        {
            foreach (var child in Children) if (child is FrameworkElement element && element.VerticalAlignment == VerticalAlignment.Stretch) element.VerticalAlignment = VerticalAlignment.Center;
            return base.MeasureOverride(availableSize);
        }
    }
    public static T? Find<T>(DependencyObject parent) where T : DependencyObject
    {
        if (parent is T current) return current;
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(parent); i++) { var result = Find<T>(VisualTreeHelper.GetChild(parent, i)); if (result != null) return result; }
        return null;
    }
}
