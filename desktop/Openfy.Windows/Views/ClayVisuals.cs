using System.Numerics;
using System.Runtime.CompilerServices;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Color = global::Windows.UI.Color;

namespace Openfy.Windows.Views;

/// <summary>
/// Windows Composition DropShadow, inner top-left highlight, inset pressed cue, and focus ring
/// helpers strictly for Lila Clay (<see cref="Ui.IsClay"/>). Clásico, Lila Glass, and PlayerWindow
/// never invoke these visual modifications.
/// </summary>
internal static class ClayVisuals
{
    public const double ContainerRadius = 22;
    public const double PillRadius = 999;
    public const int MaxTotalShadows = 64;
    public const int ReservedChromeSlots = 12;
    public const string KeepGeometryTag = "clay-keep";

    private static readonly ConditionalWeakTable<FrameworkElement, ShadowBinding> Bindings = new();
    private static readonly List<WeakReference<ShadowBinding>> LiveShadows = [];

    public static ClayTokens Tokens =>
        Themes.Clay(ThemeStartup.Theme, ThemeStartup.Resolved) ?? DarkTokens;

    public static ThemePalette DarkPalette => Themes.Get("lilac-clay", "dark");
    public static ClayTokens DarkTokens => Themes.Clay("lilac-clay", "dark")!;

    public static ThemePalette EffectivePalette(bool tinted) =>
        tinted && ThemeStartup.Light ? DarkPalette : Ui.P;

    public static ClayTokens EffectiveTokens(bool tinted) =>
        tinted ? DarkTokens : Tokens;

    public static int ActiveDropShadowCount
    {
        get
        {
            PruneLiveShadows();
            return LiveShadows.Count;
        }
    }

    private static void PruneLiveShadows()
    {
        for (int i = LiveShadows.Count - 1; i >= 0; i--)
        {
            if (!LiveShadows[i].TryGetTarget(out var binding) || binding.Disposed)
                LiveShadows.RemoveAt(i);
        }
    }

    public static Color ShadowColor(bool tinted = false)
    {
        if (tinted || !ThemeStartup.Light)
            return ArtistThemes.Color(ThemePalette.WithAlpha(DarkPalette.Scrim, 0x73));
        return ArtistThemes.Color(Tokens.Drop);
    }

    public static LinearGradientBrush HighlightBorder(bool tinted = false, ClayTokens? clay = null)
    {
        var t = clay ?? EffectiveTokens(tinted);
        var top = ArtistThemes.Color(t.Highlight);
        var clear = Color.FromArgb(0, top.R, top.G, top.B);
        return new()
        {
            StartPoint = new(0, 0),
            EndPoint = ThemeStartup.Light && !tinted ? new(0.75, 0.75) : new(0, 0.55),
            GradientStops =
            {
                new() { Color = top, Offset = 0 },
                new() { Color = clear, Offset = 1 }
            }
        };
    }

    public static LinearGradientBrush InsetBorder(bool tinted = false, ClayTokens? clay = null)
    {
        var t = clay ?? EffectiveTokens(tinted);
        var dark = ArtistThemes.Color(t.Pressed);
        var lightHex = ThemeStartup.Light && !tinted ? "#FFFFFF52" : "#FFFFFF12";
        var bottom = ArtistThemes.Color(lightHex);
        return new()
        {
            StartPoint = new(0, 0),
            EndPoint = new(0.85, 0.85),
            GradientStops =
            {
                new() { Color = dark, Offset = 0 },
                new() { Color = Color.FromArgb(0, dark.R, dark.G, dark.B), Offset = 0.52 },
                new() { Color = bottom, Offset = 1 }
            }
        };
    }

    public static string PressedHex(string baseHex, bool tinted = false)
    {
        var c = PressedColor(baseHex, tinted);
        return $"#{c.R:X2}{c.G:X2}{c.B:X2}{c.A:X2}";
    }

    public static Color PressedColor(string baseHex, bool tinted = false)
    {
        var b = ArtistThemes.Color(baseHex);
        var over = ArtistThemes.Color(EffectiveTokens(tinted).Pressed);
        double alpha = over.A / 255.0;
        byte Blend(byte under, byte top) => (byte)Math.Clamp(Math.Round(under * (1 - alpha) + top * alpha), 0, 255);
        return Color.FromArgb(0xFF, Blend(b.R, over.R), Blend(b.G, over.G), Blend(b.B, over.B));
    }

    public static void StyleFocus(FrameworkElement control, bool tinted = false, bool secondaryHalo = false)
    {
        if (!Ui.IsClay) return;
        var p = EffectivePalette(tinted);
        control.FocusVisualPrimaryBrush = Ui.Brush(p.Focus);
        control.FocusVisualSecondaryBrush = Ui.Brush(tinted ? "#101012" : p.Bg);
        control.FocusVisualPrimaryThickness = new(2);
        control.FocusVisualSecondaryThickness = new(secondaryHalo || ThemeStartup.Light ? 2 : 1);
    }

    /// <summary>Styles circular Play discs on tinted Artist, topbar, and featured cards with dark Clay accent + dark ink.</summary>
    public static void StyleTintedPlayDisc(Button play, double iconSize)
    {
        var dark = DarkPalette;
        var onAccent = Ui.Brush(dark.OnAccent);
        play.Background = Ui.Brush(dark.Accent);
        play.Foreground = onAccent;
        play.Resources["ButtonBackgroundPointerOver"] = Ui.Brush(dark.AccentHover);
        play.Resources["ButtonForegroundPointerOver"] = onAccent;
        play.Resources["ButtonBackgroundPressed"] = Ui.Brush(dark.AccentPressed);
        play.Resources["ButtonForegroundPressed"] = onAccent;
        Ui.SetIcon(play, "play", iconSize);
        StyleFocus(play, tinted: true, secondaryHalo: true);
    }

    public static Border CreateInnerHighlight(CornerRadius cornerRadius, bool tinted = false, double thickness = 1) =>
        new()
        {
            IsHitTestVisible = false,
            BorderThickness = new(thickness),
            CornerRadius = cornerRadius,
            BorderBrush = HighlightBorder(tinted),
            Tag = KeepGeometryTag
        };

    public static Border? AddInnerHighlight(Panel host, CornerRadius cornerRadius, bool tinted = false, double thickness = 1)
    {
        if (!Ui.IsClay) return null;
        var overlay = CreateInnerHighlight(cornerRadius, tinted, thickness);
        host.Children.Add(overlay);
        return overlay;
    }

    public static Grid WrapWithHighlight(UIElement child, CornerRadius cornerRadius, Thickness padding, out Border highlightOverlay, bool tinted = false)
    {
        var container = new Grid();
        if (child is FrameworkElement fe) fe.Margin = padding;
        highlightOverlay = CreateInnerHighlight(cornerRadius, tinted);
        container.Children.Add(child);
        container.Children.Add(highlightOverlay);
        return container;
    }

    public static void AttachPressed(ButtonBase button, Border? highlightOverlay = null, string? restHex = null,
        string? hoverHex = null, bool tinted = false, ShadowBinding? shadow = null)
    {
        if (!Ui.IsClay) return;
        shadow ??= Bindings.TryGetValue(button, out var b) ? b : null;
        var p = EffectivePalette(tinted);
        if (restHex != null)
        {
            var hover = hoverHex ?? (tinted ? DarkPalette.Raised : p.Raised);
            var pressed = PressedColor(restHex, tinted);
            var restBrush = Ui.Brush(restHex);
            var hoverBrush = Ui.Brush(hover);
            var pressedBrush = new SolidColorBrush(pressed);
            button.Background = restBrush;
            button.Resources["ButtonBackgroundPointerOver"] = hoverBrush;
            button.Resources["ButtonBackgroundPressed"] = pressedBrush;
        }

        void SyncPressed(bool isPressed)
        {
            if (highlightOverlay != null)
                highlightOverlay.BorderBrush = isPressed ? InsetBorder(tinted) : HighlightBorder(tinted);
            shadow?.SetPressed(isPressed);
        }

        long pressedToken = button.RegisterPropertyChangedCallback(ButtonBase.IsPressedProperty, (_, _) =>
            SyncPressed(button.IsPressed));
        PointerEventHandler canceled = (_, _) => SyncPressed(false);
        button.AddHandler(UIElement.PointerCanceledEvent, canceled, true);
        button.AddHandler(UIElement.PointerCaptureLostEvent, canceled, true);
        Ui.OnRelease(button, () =>
        {
            button.UnregisterPropertyChangedCallback(ButtonBase.IsPressedProperty, pressedToken);
            button.RemoveHandler(UIElement.PointerCanceledEvent, canceled);
            button.RemoveHandler(UIElement.PointerCaptureLostEvent, canceled);
        });
    }

    /// <summary>
    /// Attaches a sibling DropShadow behind <paramref name="target"/> inside <paramref name="hostPanel"/>.
    /// Keeps FocusVisual outside and above the shadow layer cleanly.
    /// </summary>
    public static ShadowBinding? AttachSiblingShadow(Panel hostPanel, FrameworkElement target, float cornerRadius,
        bool isChrome, bool tinted = false, float blurRadius = 22f, float offsetX = 0f, float offsetY = 8f,
        int? shadowZIndex = null, bool syncGridPosition = true, bool removeHostOnDispose = false)
    {
        if (!Ui.IsClay) return null;
        PruneLiveShadows();
        if (!isChrome && LiveShadows.Count >= MaxTotalShadows - ReservedChromeSlots) return null;
        if (LiveShadows.Count >= MaxTotalShadows) return null;

        var shadowHost = new Border
        {
            IsHitTestVisible = false,
            HorizontalAlignment = target.HorizontalAlignment,
            VerticalAlignment = target.VerticalAlignment,
            Margin = target.Margin,
            Tag = KeepGeometryTag
        };
        if (syncGridPosition)
        {
            Grid.SetRow(shadowHost, Grid.GetRow(target));
            Grid.SetColumn(shadowHost, Grid.GetColumn(target));
            Grid.SetRowSpan(shadowHost, Grid.GetRowSpan(target));
            Grid.SetColumnSpan(shadowHost, Grid.GetColumnSpan(target));
        }
        if (shadowZIndex is { } z) Canvas.SetZIndex(shadowHost, z);

        int idx = hostPanel.Children.IndexOf(target);
        if (idx >= 0) hostPanel.Children.Insert(idx, shadowHost);
        else hostPanel.Children.Add(shadowHost);

        var binding = new ShadowBinding(shadowHost, target, cornerRadius, tinted, blurRadius, offsetX, offsetY, removeHostOnDispose);
        Bindings.AddOrUpdate(target, binding);
        LiveShadows.Add(new(binding));
        return binding;
    }

    /// <summary>Wraps a card/control in a non-clipping Grid containing a behind-the-element DropShadow host.</summary>
    public static Grid WrapCardWithShadow(FrameworkElement card, float cornerRadius = (float)ContainerRadius,
        bool isChrome = false, bool tinted = false, float blurRadius = 20f, float offsetY = 7f)
    {
        var wrapper = new Grid
        {
            HorizontalAlignment = card.HorizontalAlignment,
            VerticalAlignment = card.VerticalAlignment,
            Margin = card.Margin
        };
        if (!double.IsNaN(card.Width)) { wrapper.Width = card.Width; card.Width = double.NaN; card.HorizontalAlignment = HorizontalAlignment.Stretch; }
        if (!double.IsNaN(card.Height)) { wrapper.Height = card.Height; card.Height = double.NaN; card.VerticalAlignment = VerticalAlignment.Stretch; }
        card.Margin = new(0);
        wrapper.Children.Add(card);
        AttachSiblingShadow(wrapper, card, cornerRadius, isChrome, tinted, blurRadius, 0f, offsetY, syncGridPosition: false);
        return wrapper;
    }

    /// <summary>Styles a WinUI ContentDialog with opaque clay surface, 22px radius, 3:1 border, and DropShadow.</summary>
    public static void StyleDialog(ContentDialog dialog, bool tinted = false, string? explicitBackgroundHex = null)
    {
        if (!Ui.IsClay) return;
        var p = EffectivePalette(tinted);
        var bgBrush = Ui.Brush(explicitBackgroundHex ?? p.Surface);
        var borderBrush = Ui.Brush(p.GlassBorder);

        dialog.CornerRadius = new(ContainerRadius);
        dialog.Resources["ContentDialogBackground"] = bgBrush;
        dialog.Resources["ContentDialogBorderBrush"] = borderBrush;
        dialog.Resources["ContentDialogCornerRadius"] = new CornerRadius(ContainerRadius);
        dialog.Resources["OverlayCornerRadius"] = new CornerRadius(ContainerRadius);

        ShadowBinding? dialogShadow = null;
        Border? dialogHighlight = null;

        global::Windows.Foundation.TypedEventHandler<ContentDialog, ContentDialogOpenedEventArgs>? opened = null;
        global::Windows.Foundation.TypedEventHandler<ContentDialog, ContentDialogClosedEventArgs>? closed = null;

        opened = (_, _) =>
        {
            var bgElement = FindNamed<Border>(dialog, "BackgroundElement");
            if (bgElement == null)
            {
                // Popups host ContentDialog template root inside VisualTreeHelper.GetOpenPopupsForXamlRoot.
                if (dialog.XamlRoot != null)
                {
                    foreach (var popup in VisualTreeHelper.GetOpenPopupsForXamlRoot(dialog.XamlRoot))
                    {
                        if (popup.Child is { } child && FindNamed<Border>(child, "BackgroundElement") is { } found)
                        {
                            bgElement = found;
                            break;
                        }
                    }
                }
            }
            if (bgElement == null) return;
            bgElement.CornerRadius = new(ContainerRadius);
            bgElement.BorderBrush = borderBrush;
            bgElement.BorderThickness = new(1);
            if (explicitBackgroundHex != null || bgElement.Background is not SolidColorBrush)
                bgElement.Background = bgBrush;

            if (bgElement.Parent is Panel layoutRoot)
                dialogShadow ??= AttachSiblingShadow(layoutRoot, bgElement, (float)ContainerRadius, isChrome: true, tinted: tinted, blurRadius: 28f, offsetY: 12f, removeHostOnDispose: true);

            if (dialogHighlight == null && bgElement.Child is Grid bgGrid)
            {
                dialogHighlight = CreateInnerHighlight(new(ContainerRadius), tinted);
                bgGrid.Children.Add(dialogHighlight);
            }
        };

        closed = (_, _) =>
        {
            dialog.Opened -= opened;
            dialog.Closed -= closed;
            dialogShadow?.Dispose();
            dialogShadow = null;
            if (dialogHighlight?.Parent is Panel pHost) pHost.Children.Remove(dialogHighlight);
            dialogHighlight = null;
        };

        dialog.Opened += opened;
        dialog.Closed += closed;
    }

    private static T? FindNamed<T>(DependencyObject root, string name) where T : FrameworkElement
    {
        if (root is T fe && fe.Name == name) return fe;
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
        {
            if (FindNamed<T>(VisualTreeHelper.GetChild(root, i), name) is { } match)
                return match;
        }
        return null;
    }

    public static bool HasDropShadow(FrameworkElement? element) =>
        element != null && Bindings.TryGetValue(element, out var b) && !b.Disposed && b.HasVisualShadow;

    public static Color? DropShadowColor(FrameworkElement? element) =>
        element != null && Bindings.TryGetValue(element, out var b) && !b.Disposed ? b.CurrentColor : null;

    public static bool IsShadowBehindTarget(FrameworkElement? element) =>
        element != null && Bindings.TryGetValue(element, out var b) && !b.Disposed && b.IsBehindTarget();

    public static bool HasAnyDropShadowInSubtree(DependencyObject? node)
    {
        if (node == null) return false;
        if (node is FrameworkElement fe && HasDropShadow(fe)) return true;
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(node); i++)
            if (HasAnyDropShadowInSubtree(VisualTreeHelper.GetChild(node, i))) return true;
        return false;
    }

    internal sealed class ShadowBinding : IDisposable
    {
        private readonly Border shadowHost;
        private readonly FrameworkElement target;
        private readonly float blurRadius, offsetX, offsetY;
        private readonly bool removeHostOnDispose;
        private float cornerRadius;
        private bool tinted;
        private bool isPressed;
        private bool initialized;
        private bool syncing;

        private SpriteVisual? sprite;
        private DropShadow? shadow;
        private CompositionColorBrush? maskColorBrush;
        private CompositionRoundedRectangleGeometry? rectGeo;
        private CompositionSpriteShape? shape;
        private ShapeVisual? shapeVisual;
        private CompositionVisualSurface? visualSurface;
        private CompositionSurfaceBrush? maskBrush;

        private readonly long visToken;
        private readonly SizeChangedEventHandler sizedHandler;
        private readonly RoutedEventHandler loadedHandler;
        private readonly RoutedEventHandler unloadedHandler;

        public bool Disposed { get; private set; }
        public bool HasVisualShadow => !Disposed && shadow != null && sprite?.Shadow != null;
        public Color CurrentColor { get; private set; }

        public ShadowBinding(Border shadowHost, FrameworkElement target, float cornerRadius, bool tinted,
            float blurRadius, float offsetX, float offsetY, bool removeHostOnDispose = false)
        {
            this.shadowHost = shadowHost;
            this.target = target;
            this.cornerRadius = cornerRadius;
            this.tinted = tinted;
            this.blurRadius = blurRadius;
            this.offsetX = offsetX;
            this.offsetY = offsetY;
            this.removeHostOnDispose = removeHostOnDispose;

            sizedHandler = (_, _) => Sync();
            loadedHandler = (_, _) => Sync();
            unloadedHandler = (_, _) => UpdateVisibility();
            target.SizeChanged += sizedHandler;
            target.Loaded += loadedHandler;
            target.Unloaded += unloadedHandler;
            visToken = target.RegisterPropertyChangedCallback(UIElement.VisibilityProperty, (_, _) => UpdateVisibility());
            Ui.OnRelease(target, Dispose);

            CurrentColor = ShadowColor(tinted);
            Sync();
        }

        public bool IsBehindTarget()
        {
            if (Disposed || shadowHost.Parent is not Panel panel) return false;
            int shadowIndex = panel.Children.IndexOf(shadowHost);
            int targetIndex = panel.Children.IndexOf(target);
            if (shadowIndex < 0 || targetIndex < 0) return false;
            int sz = Canvas.GetZIndex(shadowHost), tz = Canvas.GetZIndex(target);
            return sz < tz || (sz == tz && shadowIndex < targetIndex);
        }

        public void SetTinted(bool nextTinted)
        {
            if (Disposed || tinted == nextTinted) return;
            tinted = nextTinted;
            ApplyShadowAppearance();
        }

        public void SetCornerRadius(float radius)
        {
            if (Disposed || MathF.Abs(cornerRadius - radius) < 0.25f) return;
            cornerRadius = radius;
            Sync();
        }

        public void SetPressed(bool pressed)
        {
            if (Disposed || isPressed == pressed) return;
            isPressed = pressed;
            ApplyShadowAppearance();
        }

        public void SyncPlacement()
        {
            if (Disposed) return;
            shadowHost.HorizontalAlignment = target.HorizontalAlignment;
            shadowHost.VerticalAlignment = target.VerticalAlignment;
            shadowHost.Margin = target.Margin;
            shadowHost.Width = target.ActualWidth > 0 ? target.ActualWidth : target.Width;
            shadowHost.Height = target.ActualHeight > 0 ? target.ActualHeight : target.Height;
            UpdateVisibility();
        }

        private void UpdateVisibility()
        {
            if (Disposed) return;
            bool visible = target.Visibility == Visibility.Visible;
            shadowHost.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
            if (sprite != null) sprite.IsVisible = visible;
            if (visible && !initialized && !syncing) Sync();
        }

        private void EnsureInitialized()
        {
            if (initialized || Disposed) return;
            initialized = true;
            var hostVisual = ElementCompositionPreview.GetElementVisual(shadowHost);
            var compositor = hostVisual.Compositor;

            shadow = compositor.CreateDropShadow();
            if (cornerRadius > 0.25f)
            {
                maskColorBrush = compositor.CreateColorBrush(Colors.White);
                rectGeo = compositor.CreateRoundedRectangleGeometry();
                shape = compositor.CreateSpriteShape(rectGeo);
                shape.FillBrush = maskColorBrush;
                shapeVisual = compositor.CreateShapeVisual();
                shapeVisual.Shapes.Add(shape);
                visualSurface = compositor.CreateVisualSurface();
                visualSurface.SourceVisual = shapeVisual;
                maskBrush = compositor.CreateSurfaceBrush(visualSurface);
                maskBrush.Stretch = CompositionStretch.Fill;
                shadow.Mask = maskBrush;
            }

            sprite = compositor.CreateSpriteVisual();
            sprite.Shadow = shadow;
            ElementCompositionPreview.SetElementChildVisual(shadowHost, sprite);
            ApplyShadowAppearance();
        }

        private void ApplyShadowAppearance()
        {
            var col = ShadowColor(tinted);
            CurrentColor = col;
            if (shadow == null) return;
            float baseOpacity = col.A / 255f;
            shadow.Color = Color.FromArgb(255, col.R, col.G, col.B);
            shadow.Opacity = isPressed ? baseOpacity * 0.35f : baseOpacity;
            shadow.BlurRadius = isPressed ? MathF.Max(8f, blurRadius * 0.45f) : blurRadius;
            shadow.Offset = new Vector3(offsetX, isPressed ? MathF.Min(2f, offsetY) : offsetY, 0f);
        }

        public void Sync()
        {
            if (Disposed || syncing) return;
            syncing = true;
            try
            {
                UpdateVisibility();
                double aw = target.ActualWidth > 0 ? target.ActualWidth : double.IsFinite(target.Width) ? target.Width : 0;
                double ah = target.ActualHeight > 0 ? target.ActualHeight : double.IsFinite(target.Height) ? target.Height : 0;
                if (aw <= 1 || ah <= 1) return;

                shadowHost.HorizontalAlignment = target.HorizontalAlignment;
                shadowHost.VerticalAlignment = target.VerticalAlignment;
                shadowHost.Margin = target.Margin;
                shadowHost.Width = aw;
                shadowHost.Height = ah;

                EnsureInitialized();
                if (sprite == null) return;
                var size = new Vector2((float)aw, (float)ah);
                sprite.Size = size;
                if (cornerRadius > 0.25f && rectGeo != null && shapeVisual != null && visualSurface != null)
                {
                    float r = MathF.Min(cornerRadius, MathF.Min(size.X, size.Y) * 0.5f);
                    rectGeo.Size = size;
                    rectGeo.CornerRadius = new Vector2(r, r);
                    shapeVisual.Size = size;
                    visualSurface.SourceSize = size;
                }
            }
            finally { syncing = false; }
        }

        public void Dispose()
        {
            if (Disposed) return;
            Disposed = true;
            Bindings.Remove(target);
            target.SizeChanged -= sizedHandler;
            target.Loaded -= loadedHandler;
            target.Unloaded -= unloadedHandler;
            target.UnregisterPropertyChangedCallback(UIElement.VisibilityProperty, visToken);

            try
            {
                ElementCompositionPreview.SetElementChildVisual(shadowHost, null);
                if (sprite != null) { sprite.Shadow = null; sprite.Dispose(); sprite = null; }
                if (shadow != null) { shadow.Mask = null; shadow.Dispose(); shadow = null; }
                if (maskBrush != null) { maskBrush.Surface = null; maskBrush.Dispose(); maskBrush = null; }
                if (visualSurface != null) { visualSurface.SourceVisual = null; visualSurface.Dispose(); visualSurface = null; }
                if (shapeVisual != null) { shapeVisual.Shapes.Clear(); shapeVisual.Dispose(); shapeVisual = null; }
                if (shape != null) { shape.Geometry = null; shape.FillBrush = null; shape.Dispose(); shape = null; }
                rectGeo?.Dispose(); rectGeo = null;
                maskColorBrush?.Dispose(); maskColorBrush = null;
                if (removeHostOnDispose && shadowHost.Parent is Panel panel) panel.Children.Remove(shadowHost);
            }
            catch { }
        }
    }
}
