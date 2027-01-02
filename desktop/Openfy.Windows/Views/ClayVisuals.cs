using System.Numerics;
using System.Runtime.CompilerServices;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Automation.Provider;
using Openfy.Windows.Services;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Color = global::Windows.UI.Color;

namespace Openfy.Windows.Views;

internal static class ClayVisuals
{
    public static double ContainerRadius => Tokens.Radii.Card;
    public static double PillRadius => Tokens.Radii.Control;
    public static double ArtRadius => Tokens.Radii.Art;
    public static double ShellRadius => Tokens.Radii.Shell;
    public const double Rim = 1.5;
    public const int MaxTotalShadows = ClayShadowBudget.Capacity;
    public const string KeepGeometryTag = "clay-keep";

    private static readonly ConditionalWeakTable<FrameworkElement, ShadowBinding> Bindings = new();
    private static readonly ConditionalWeakTable<ButtonBase, PressedBinding> PressedBindings = new();
    private static readonly ConditionalWeakTable<FrameworkElement, PillGeometry> Pills = new();
    private sealed record PebbleStyle(bool Tinted, double Diameter, ClayTint? Tint, bool FixedDark);
    private static readonly ConditionalWeakTable<Button, PebbleStyle> Pebbles = new();
    [ThreadStatic] private static ClayShadowBudget? budget;
    private static ClayShadowBudget Budget => budget ??= new();
    public static int ActiveDropShadowCount => Budget.InUse;
    private static ClayTint? activeTint;
    private static ThemePalette? activeTintPalette;
    private static ClayTokens? activeTintTokens;

    public static ClayTint? ActiveTint => activeTint;

    public static ClayTokens Tokens =>
        Themes.Clay(ThemeStartup.Theme, ThemeStartup.Resolved) ?? DarkTokens;

    public static ThemePalette DarkPalette => Themes.Get("clay", "dark");
    public static ClayTokens DarkTokens => Themes.Clay("clay", "dark")!;

    /// <summary>Updates the active Clay tint used across chrome and controls on album/artist pages.</summary>
    public static bool SetActiveTint(ClayTint? tint)
    {
        if (Equals(activeTint, tint)) return false;
        activeTint = tint;
        if (tint is null)
        {
            activeTintPalette = null;
            activeTintTokens = null;
        }
        else
        {
            activeTintPalette = BuildTintedPalette(tint);
            activeTintTokens = BuildTintedTokens(tint);
        }
        return true;
    }

    private static string MixHex(string a, string b, double t)
    {
        var color = ArtistThemes.Mix(ArtistThemes.Color(a), ArtistThemes.Color(b), t);
        return $"#{color.R:X2}{color.G:X2}{color.B:X2}";
    }

    private static ThemePalette BuildTintedPalette(ClayTint tint)
    {
        var d = DarkPalette;
        bool light = tint.Text == "#000000";
        string focus = light ? tint.Text : MixHex(tint.Text, "#FFFFFF", .25);
        return new(
            Bg: tint.Slab,
            Surface: tint.Surface,
            SurfaceAlt: MixHex(tint.Slab, tint.Surface, .50),
            Raised: tint.Raised,
            RaisedAlt: MixHex(tint.Surface, tint.Raised, .60),
            Text: tint.Text,
            TextStrong: light ? tint.Text : MixHex(tint.Text, "#FFFFFF", .60),
            TextMuted: tint.TextMuted,
            TextSubtle: tint.TextMuted,
            Accent: tint.Accent,
            AccentHover: MixHex(tint.Accent, "#FFFFFF", .18),
            AccentPressed: MixHex(tint.Accent, tint.Slab, .16),
            OnAccent: tint.OnAccent,
            Focus: focus,
            Line: light ? "#00000026" : "#FFFFFF26",
            Overlay: tint.Text,
            Scrim: "#000000",
            Glass: d.Glass,
            GlassSolid: d.GlassSolid,
            FrameBackground: tint.Slab,
            FrameSurface: tint.Surface,
            FrameMuted: tint.TextMuted,
            FrameEdge: tint.Boundary,
            SidebarGlass: d.SidebarGlass,
            PlayerGlass: d.PlayerGlass,
            PanelMuted: tint.TextMuted,
            TextSoft: tint.Text,
            TextBody: tint.Text,
            TextSecondary: tint.TextMuted,
            TextMeta: tint.TextMuted,
            TextFaint: MixHex(tint.TextMuted, tint.Slab, .15),
            ChipSelected: tint.Text,
            OnChipSelected: tint.OnAccent,
            Tile: tint.Raised,
            ArtworkFallback: tint.Surface,
            Skeleton: tint.Surface,
            DragSurface: MixHex(tint.Raised, "#FFFFFF", .08),
            FocusSoft: MixHex(tint.Accent, "#FFFFFF", .35),
            AccentSoft: MixHex(tint.Accent, tint.Slab, .28),
            StatusOffline: tint.TextMuted,
            AvatarFill: tint.Raised,
            AvatarInk: tint.Text,
            OnText: tint.OnAccent,
            GlassBorder: ThemePalette.WithAlpha(tint.Text, 0x73),
            Danger: light ? "#9C1D29" : "#FF8A9A");
    }

    private static ClayTokens BuildTintedTokens(ClayTint tint) => new(
        DarkTokens.Radii,
        tint.Well,
        tint.Boundary,
        tint.DropContact,
        tint.DropAmbient,
        tint.Highlight,
        tint.Shade,
        tint.Text == "#000000" ? "#00000031" : "#0000008C",
        new(tint.Accent, "#FFFFFF40", ThemePalette.WithAlpha(tint.Accent, 0x40)))
    {
        Raised = tint.Raised
    };

    public static ThemePalette EffectivePalette(bool tinted, bool fixedDark = false) =>
        tinted ? (!fixedDark && activeTintPalette != null ? activeTintPalette : DarkPalette) : Ui.P;

    public static ClayTokens EffectiveTokens(bool tinted, bool fixedDark = false) =>
        tinted ? (!fixedDark && activeTintTokens != null ? activeTintTokens : DarkTokens) : Tokens;

    public static string ChromeFill(bool tinted, bool fixedDark = false) =>
        tinted ? EffectivePalette(true, fixedDark).Raised : ThemeStartup.Light ? Ui.P.Surface : Ui.P.Raised;

    public static string TopbarFill(bool tinted) =>
        tinted && activeTint != null ? activeTint.Surface : Ui.P.Surface;

    private static Color WithAlpha(Color color, byte alpha) => Color.FromArgb(alpha, color.R, color.G, color.B);

    private static Color Drop(string token, bool tinted, bool fixedDark = false)
    {
        var color = ArtistThemes.Color(token);
        if (!tinted) return color;
        return fixedDark || activeTint is null
            ? WithAlpha(ArtistThemes.Color(DarkTokens.Shade), color.A)
            : color;
    }

    public static Color ShadowColor(bool tinted = false, bool fixedDark = false) =>
        Drop(EffectiveTokens(tinted, fixedDark).DropContact, tinted, fixedDark);

    private static LinearGradientBrush Gradient(bool vertical, params (double Offset, Color Color)[] stops)
    {
        var brush = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = vertical ? new(0, 1) : new(1, 1) };
        foreach (var (offset, color) in stops) brush.GradientStops.Add(new() { Offset = offset, Color = color });
        return brush;
    }

    public static LinearGradientBrush HighlightBorder(bool tinted = false, bool fixedDark = false)
    {
        var t = EffectiveTokens(tinted, fixedDark);
        var light = ArtistThemes.Color(t.Highlight);
        var shade = ArtistThemes.Color(t.Shade);
        return Gradient(false, (0, light), (.50, WithAlpha(light, 0)), (1, shade));
    }

    public static LinearGradientBrush InsetBorder(bool tinted = false, bool fixedDark = false)
    {
        var t = EffectiveTokens(tinted, fixedDark);
        var dark = ArtistThemes.Color(t.Pressed);
        var light = ArtistThemes.Color(t.Highlight);
        return Gradient(false, (0, dark), (.52, WithAlpha(dark, 0)), (1, light));
    }

    private static Color Blend(Color under, Color over, double strength = 1)
    {
        double alpha = over.A / 255.0 * strength;
        byte Mix(byte a, byte b) => (byte)Math.Round(a + (b - a) * alpha);
        return Color.FromArgb(255, Mix(under.R, over.R), Mix(under.G, over.G), Mix(under.B, over.B));
    }

    // The opaque fill carries the two inset gradients. WinUI clips a control background to its
    // CornerRadius; putting the shading in the background also keeps it beneath text and icons.
    public static Brush MoldedFill(string fill, bool tinted = false, bool pebble = false, bool accent = false, bool fixedDark = false)
    {
        var t = EffectiveTokens(tinted, fixedDark);
        var color = ArtistThemes.Color(fill);
        var light = ArtistThemes.Color(pebble ? t.Pebble.Gloss : t.Highlight);
        var shade = ArtistThemes.Color(t.Shade);
        return Gradient(pebble, (0, Blend(color, light, pebble ? 1 : accent ? .15 : .48)), (.23, color),
            (.72, color), (1, Blend(color, shade, .82)));
    }

    public static Brush WellFill(bool tinted = false, bool pressed = false, string? fill = null, bool fixedDark = false)
    {
        var t = EffectiveTokens(tinted, fixedDark);
        var color = ArtistThemes.Color(fill ?? t.Well);
        var shade = ArtistThemes.Color(pressed ? t.Pressed : t.DropContact);
        var light = ArtistThemes.Color(t.Highlight);
        return Gradient(false, (0, Blend(color, shade)), (.32, color), (.73, color),
            (1, Blend(color, light, .26)));
    }

    private static Brush ContactEdge(bool tinted, bool fixedDark = false) =>
        Gradient(false, (0, ArtistThemes.Color(EffectiveTokens(tinted, fixedDark).Highlight)),
            (.48, Colors.Transparent), (1, ShadowColor(tinted, fixedDark)));

    public static void StyleInput(Control input, bool tinted = false)
    {
        if (!Ui.IsClay) return;
        var p = EffectivePalette(tinted);
        var tokens = EffectiveTokens(tinted);
        input.Background = WellFill(tinted);
        input.BorderBrush = Ui.Brush(tokens.Boundary);
        input.BorderThickness = new(Rim);
        input.CornerRadius = new(ArtRadius);
        input.Foreground = Ui.Brush(p.Text);
        if (input is TextBox text)
        {
            text.PlaceholderForeground = Ui.Brush(p.TextMuted);
            foreach (string state in new[] { "PointerOver", "Focused" })
            {
                text.Resources["TextControlBackground" + state] = text.Background;
                text.Resources["TextControlBorderBrush" + state] = text.BorderBrush;
                text.Resources["TextControlForeground" + state] = text.Foreground;
                text.Resources["TextControlPlaceholderForeground" + state] = text.PlaceholderForeground;
            }
        }
        else if (input is ComboBox)
        {
            foreach (string state in new[] { "PointerOver", "Pressed" })
            {
                input.Resources["ComboBoxBackground" + state] = input.Background;
                input.Resources["ComboBoxBorderBrush" + state] = input.BorderBrush;
            }
        }
        StyleFocus(input, tinted);
    }

    public static void StyleSwitch(ToggleSwitch toggle)
    {
        const string styledKey = "OpenfyClaySwitch";
        if (!Ui.IsClay || toggle.Resources.ContainsKey(styledKey)) return;
        toggle.Resources[styledKey] = true;

        // WinUI animates both native tracks and their brushes. Paint the well between the
        // tracks and the knob so the template can continue to own its input and state changes.
        var well = new Border
        {
            BorderThickness = new(Rim),
            IsHitTestVisible = false
        };
        void SyncWell()
        {
            if (toggle.IsOn)
            {
                var accent = ArtistThemes.Color(Ui.P.Accent);
                var rimTop = ArtistThemes.Mix(accent, Colors.Black, 0.24);
                var rimMid = ArtistThemes.Mix(accent, Colors.Black, 0.14);
                var rimBottom = ArtistThemes.Mix(accent, Colors.Black, 0.08);
                well.Background = Ui.Brush(Ui.P.Accent);
                well.BorderBrush = Gradient(true, (0, rimTop), (0.55, rimMid), (1, rimBottom));
            }
            else
            {
                well.Background = WellFill();
                well.BorderBrush = Ui.Brush(Tokens.Boundary);
            }
        }
        void ApplyWell()
        {
            SyncWell();
            if (well.Parent != null) return;
            if (FindNamed<Microsoft.UI.Xaml.Shapes.Rectangle>(toggle, "SwitchKnobBounds") is not { Parent: Grid host } track) return;
            well.Width = track.Width;
            well.Height = track.Height;
            well.CornerRadius = new(Math.Min(PillRadius, track.Height / 2));
            Grid.SetRow(well, Grid.GetRow(track));
            Grid.SetColumn(well, Grid.GetColumn(track));
            host.Children.Insert(host.Children.IndexOf(track) + 1, well);
        }
        RoutedEventHandler loaded = (_, _) => ApplyWell();
        RoutedEventHandler toggled = (_, _) => SyncWell();
        toggle.Loaded += loaded;
        toggle.Toggled += toggled;
        Ui.OnRelease(toggle, () =>
        {
            toggle.Loaded -= loaded;
            toggle.Toggled -= toggled;
        });
        if (toggle.IsLoaded) ApplyWell();
        var offKnob = Ui.Brush(Ui.P.TextMuted);
        var onKnob = Ui.Brush(Ui.P.Raised);
        var onTrack = Ui.Brush(Ui.P.Accent);
        foreach (string state in new[] { "", "PointerOver", "Pressed" })
        {
            toggle.Resources["ToggleSwitchKnobFillOff" + state] = offKnob;
            toggle.Resources["ToggleSwitchKnobFillOn" + state] = onKnob;
            toggle.Resources["ToggleSwitchFillOn" + state] = onTrack;
            toggle.Resources["ToggleSwitchStrokeOn" + state] = onTrack;
        }
        StyleFocus(toggle);
    }

    public static void SetPill(FrameworkElement element, double radius)
    {
        if (radius < PillRadius)
        {
            if (Pills.TryGetValue(element, out var old)) old.Dispose();
            SetRadius(element, radius);
            if (Bindings.TryGetValue(element, out var binding))
                binding.SetCornerRadius((float)radius);
            return;
        }
        Pills.GetValue(element, control => new PillGeometry(control)).Sync();
    }

    private static void SetRadius(FrameworkElement element, double radius)
    {
        if (element is Control control) control.CornerRadius = new(radius);
        else if (element is Border border) border.CornerRadius = new(radius);
    }

    private sealed class PillGeometry : IDisposable
    {
        private readonly FrameworkElement element;
        private readonly SizeChangedEventHandler resized;
        private bool disposed;

        public PillGeometry(FrameworkElement element)
        {
            this.element = element;
            resized = (_, _) => Sync();
            element.SizeChanged += resized;
            Ui.OnRelease(element, Dispose);
        }

        public void Sync()
        {
            double height = element.ActualHeight > 0 ? element.ActualHeight : double.IsFinite(element.Height) ? element.Height : element.MinHeight;
            double width = element.ActualWidth > 0 ? element.ActualWidth : double.IsFinite(element.Width) ? element.Width : height;
            SetRadius(element, Math.Min(PillRadius, Math.Min(width, height) / 2));
        }

        public void Dispose()
        {
            if (disposed) return;
            disposed = true;
            element.SizeChanged -= resized;
            Pills.Remove(element);
        }
    }

    public static void StyleButton(ButtonBase button, bool tinted = false, bool accent = false,
        bool selected = false, bool flat = false, bool pebble = false, double? radius = null, bool fixedDark = false)
    {
        if (!Ui.IsClay) return;
        var p = EffectivePalette(tinted, fixedDark);
        var t = EffectiveTokens(tinted, fixedDark);
        string fill = pebble ? t.Pebble.Fill : accent ? p.Accent : p.Raised;
        string ink = accent || pebble ? p.OnAccent : selected ? p.Accent : p.Text;
        string prefix = button is ToggleButton ? "ToggleButton" : "Button";
        SetPill(button, radius ?? PillRadius);
        button.Background = selected ? WellFill(tinted, fixedDark: fixedDark) : flat ? Ui.Brush(ThemePalette.WithAlpha(p.Overlay, 0)) : MoldedFill(fill, tinted, pebble, accent, fixedDark);
        button.Foreground = Ui.Brush(ink);
        button.BorderThickness = new(selected ? Rim : flat || pebble ? 0 : 1);
        button.BorderBrush = selected ? Ui.Brush(t.Boundary) : ContactEdge(tinted, fixedDark);
        foreach (string state in button is ToggleButton ? new[] { "", "Checked" } : new[] { "" })
        {
            if (state != "") button.Resources[prefix + "Background" + state] = button.Background;
            button.Resources[prefix + "Background" + state + "PointerOver"] =
                flat && !selected ? MoldedFill(p.Surface, tinted, fixedDark: fixedDark) : button.Background;
            button.Resources[prefix + "Background" + state + "Pressed"] = WellFill(tinted, pressed: true,
                fill: accent || pebble ? fill : null, fixedDark: fixedDark);
            if (state != "")
            {
                button.Resources[prefix + "BorderBrush" + state] = button.BorderBrush;
                button.Resources[prefix + "Foreground" + state] = button.Foreground;
            }
            foreach (string interaction in new[] { "PointerOver", "Pressed" })
            {
                button.Resources[prefix + "BorderBrush" + state + interaction] = button.BorderBrush;
                button.Resources[prefix + "Foreground" + state + interaction] = button.Foreground;
            }
        }
        StyleFocus(button, tinted, fixedDark);
        AttachPressed(button, tinted: tinted, fixedDark: fixedDark);
        if (Bindings.TryGetValue(button, out var shadow))
        {
            shadow.SetTinted(tinted);
            shadow.SetDebossed(selected || flat);
        }
    }

    public static void StyleTertiary(Button button, bool tinted = false)
    {
        if (!Ui.IsClay) return;
        StyleButton(button, tinted, flat: true);
        button.Foreground = Ui.Brush(EffectivePalette(tinted).Accent);
        button.Resources["ButtonForegroundPointerOver"] = button.Foreground;
        button.Resources["ButtonForegroundPressed"] = button.Foreground;
    }

    public static Style FlyoutSurface(bool tinted)
    {
        var style = new Style(typeof(FlyoutPresenter));
        style.Setters.Add(new Setter(Control.BackgroundProperty, MoldedFill(ChromeFill(tinted), tinted)));
        style.Setters.Add(new Setter(Control.CornerRadiusProperty, new CornerRadius(ContainerRadius)));
        style.Setters.Add(new Setter(Control.BorderThicknessProperty, new Thickness(1)));
        style.Setters.Add(new Setter(Control.BorderBrushProperty, HighlightBorder(tinted)));
        return style;
    }

    public static void StyleChoice(ButtonBase button, bool selected, bool tinted = false, bool raisedSelection = false)
    {
        StyleButton(button, tinted, selected: selected && !raisedSelection, flat: raisedSelection && !selected);
        var p = EffectivePalette(tinted);
        var ink = Ui.Brush(selected ? p.Accent : p.Text);
        button.FontWeight = selected ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
        button.Foreground = ink;
        if (button.Content is string label)
            button.Content = ChoiceCopy(label, selected, ink);
        else if (button.Content is StackPanel { Tag: string name })
            button.Content = ChoiceCopy(name, selected, ink);
        AutomationProperties.SetItemStatus(button, selected ? "Seleccionado" : "");
        if (button is ClayChoice choice) choice.SetSelected(selected);
    }

    private static StackPanel ChoiceCopy(string label, bool selected, Brush ink)
    {
        var text = Ui.Text(label, 13, selected);
        text.Foreground = ink;
        var row = Ui.Row(text);
        row.Tag = label;
        if (selected)
        {
            var check = Ui.Icon("check", 13);
            Ui.Tint(check, ink);
            row.Children.Insert(0, check);
        }
        return row;
    }

    // Preserve the existing Button invocation behavior and expose persistent selection to UI Automation.
    internal sealed partial class ClayChoice : Button
    {
        public bool Selected { get; private set; }

        public void SetSelected(bool value)
        {
            if (Selected == value) return;
            bool oldValue = Selected;
            Selected = value;
            FrameworkElementAutomationPeer.FromElement(this)?.RaisePropertyChangedEvent(
                SelectionItemPatternIdentifiers.IsSelectedProperty, oldValue, value);
        }

        protected override AutomationPeer OnCreateAutomationPeer() => new ChoicePeer(this);

        private sealed partial class ChoicePeer(ClayChoice owner) : ButtonAutomationPeer(owner), ISelectionItemProvider
        {
            public bool IsSelected => owner.Selected;
            public IRawElementProviderSimple? SelectionContainer
            {
                get
                {
                    for (DependencyObject? parent = VisualTreeHelper.GetParent(owner); parent != null; parent = VisualTreeHelper.GetParent(parent))
                        if (parent is ClayChoiceGroup element
                            && FrameworkElementAutomationPeer.CreatePeerForElement(element) is { } peer)
                            return ProviderFromPeer(peer);
                    return null;
                }
            }
            protected override object GetPatternCore(PatternInterface patternInterface) =>
                patternInterface == PatternInterface.SelectionItem ? this : base.GetPatternCore(patternInterface);
            public void Select() { if (!IsSelected) ((IInvokeProvider)this).Invoke(); }
            public void AddToSelection() => Select();
            public void RemoveFromSelection() { }
        }
    }

    internal sealed partial class ClayChoiceGroup : Grid
    {
        protected override AutomationPeer OnCreateAutomationPeer() => new GroupPeer(this);

        private sealed partial class GroupPeer(ClayChoiceGroup owner) : FrameworkElementAutomationPeer(owner), ISelectionProvider
        {
            public bool CanSelectMultiple => false;
            public bool IsSelectionRequired => false;

            protected override AutomationControlType GetAutomationControlTypeCore() => AutomationControlType.Group;
            protected override object GetPatternCore(PatternInterface patternInterface) =>
                patternInterface == PatternInterface.Selection ? this : base.GetPatternCore(patternInterface);

            public IRawElementProviderSimple[] GetSelection() => SelectedPeers(owner).ToArray();

            private IEnumerable<IRawElementProviderSimple> SelectedPeers(DependencyObject root)
            {
                if (root is ClayChoice { Selected: true } choice && CreatePeerForElement(choice) is { } peer)
                    yield return ProviderFromPeer(peer);
                for (int i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
                    foreach (var item in SelectedPeers(VisualTreeHelper.GetChild(root, i)))
                        yield return item;
            }
        }
    }

    public static string PressedHex(string baseHex, bool tinted = false, bool fixedDark = false)
    {
        var c = PressedColor(baseHex, tinted, fixedDark);
        return $"#{c.R:X2}{c.G:X2}{c.B:X2}{c.A:X2}";
    }

    public static Color PressedColor(string baseHex, bool tinted = false, bool fixedDark = false)
    {
        var b = ArtistThemes.Color(baseHex);
        var over = ArtistThemes.Color(EffectiveTokens(tinted, fixedDark).Pressed);
        double alpha = over.A / 255.0;
        byte Blend(byte under, byte top) => (byte)Math.Clamp(Math.Round(under * (1 - alpha) + top * alpha), 0, 255);
        return Color.FromArgb(0xFF, Blend(b.R, over.R), Blend(b.G, over.G), Blend(b.B, over.B));
    }

    public static void StyleFocus(FrameworkElement control, bool tinted = false, bool fixedDark = false)
    {
        if (!Ui.IsClay) return;
        control.FocusVisualPrimaryBrush = Ui.Brush(EffectivePalette(tinted, fixedDark).Focus);
        control.FocusVisualPrimaryThickness = new(2);
        control.FocusVisualSecondaryThickness = new(0);
        control.FocusVisualMargin = new(-5);
    }

    public static void StyleTintedPlayDisc(Button play, double iconSize)
    {
        StyleButton(play, tinted: true, accent: true);
        Ui.SetIcon(play, "play", iconSize);
    }

    public static void StylePebble(Button play, bool tinted, bool fixedDark = false)
    {
        double diameter = double.IsFinite(play.Width) ? play.Width : play.MinWidth;
        var currentTint = tinted && !fixedDark ? activeTint : null;
        if (Pebbles.TryGetValue(play, out var previous) && previous.Tinted == tinted
            && previous.Diameter == diameter && Equals(previous.Tint, currentTint) && previous.FixedDark == fixedDark) return;
        Pebbles.Remove(play);
        Pebbles.Add(play, new(tinted, diameter, currentTint, fixedDark));
        StyleButton(play, tinted, pebble: true, radius: diameter / 2, fixedDark: fixedDark);
        var palette = EffectivePalette(tinted, fixedDark);
        var disabled = Blend(ArtistThemes.Color(ChromeFill(tinted, fixedDark)), ArtistThemes.Color(EffectiveTokens(tinted, fixedDark).Pebble.Fill), .45);
        StateBrushes.Register(play, "ButtonBackgroundDisabled", "ButtonForegroundDisabled", "ButtonBorderBrushDisabled")
            .Set(disabled, "ButtonBackgroundDisabled")
            .Set(ArtistThemes.Color(palette.OnAccent), "ButtonForegroundDisabled")
            .Set(Colors.Transparent, "ButtonBorderBrushDisabled");
        if (play.Content is FrameworkElement icon) Ui.Tint(icon, play.Foreground);
        if (Bindings.TryGetValue(play, out var shadow))
            shadow.SetCornerRadius((float)(diameter / 2));
    }

    public static void ClearPebble(Button play)
    {
        Pebbles.Remove(play);
        StateBrushes.Release(play);
        foreach (string key in new[] { "ButtonBackgroundDisabled", "ButtonForegroundDisabled", "ButtonBorderBrushDisabled" })
            play.Resources.Remove(key);
        ClearPress(play);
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
        string? hoverHex = null, bool tinted = false, bool fixedDark = false)
    {
        if (!Ui.IsClay) return;
        if (restHex != null)
        {
            button.Background = MoldedFill(restHex, tinted, fixedDark: fixedDark);
            button.Resources["ButtonBackgroundPointerOver"] = MoldedFill(hoverHex ?? restHex, tinted, fixedDark: fixedDark);
            button.Resources["ButtonBackgroundPressed"] = WellFill(tinted, pressed: true, fixedDark: fixedDark);
        }

        var binding = PressedBindings.GetValue(button, key => new PressedBinding(key));
        binding.Tinted = tinted;
        binding.FixedDark = fixedDark;
        if (highlightOverlay != null) binding.Highlight = highlightOverlay;
        if (Bindings.TryGetValue(button, out var shadow)) shadow.SetTinted(tinted);
        binding.Sync();
    }

    public static bool HandlesPress(ButtonBase button) => PressedBindings.TryGetValue(button, out _);

    public static void ClearPress(ButtonBase button)
    {
        if (PressedBindings.TryGetValue(button, out var pressed)) pressed.Dispose();
    }

    private sealed class PressedBinding : IDisposable
    {
        private readonly ButtonBase button;
        private readonly ScaleTransform scale = new();
        private readonly long token;
        private bool disposed;
        public Border? Highlight { get; set; }
        public bool Tinted { get; set; }
        public bool FixedDark { get; set; }

        public PressedBinding(ButtonBase button)
        {
            this.button = button;
            button.RenderTransformOrigin = new(.5, .5);
            button.RenderTransform = scale;
            token = button.RegisterPropertyChangedCallback(ButtonBase.IsPressedProperty, (_, _) => Sync());
            Ui.OnRelease(button, Dispose);
        }

        public void Dispose()
        {
            if (disposed) return;
            disposed = true;
            button.UnregisterPropertyChangedCallback(ButtonBase.IsPressedProperty, token);
            if (button.RenderTransform == scale) button.ClearValue(UIElement.RenderTransformProperty);
            PressedBindings.Remove(button);
        }

        public void Sync()
        {
            bool pressed = button.IsPressed;
            scale.ScaleX = scale.ScaleY = pressed && WindowsIntegration.AnimationsEnabled ? .97 : 1;
            if (Highlight != null)
                Highlight.BorderBrush = pressed ? InsetBorder(Tinted, FixedDark) : HighlightBorder(Tinted, FixedDark);
            if (Bindings.TryGetValue(button, out var shadow)) shadow.SetPressed(pressed);
        }
    }

    /// <summary>
    /// Attaches a sibling DropShadow behind <paramref name="target"/> inside <paramref name="hostPanel"/>.
    /// Keeps FocusVisual outside and above the shadow layer cleanly.
    /// </summary>
    public static ShadowBinding? AttachSiblingShadow(Panel hostPanel, FrameworkElement target, float cornerRadius,
        bool isChrome, bool tinted = false, float blurRadius = 22f, float offsetX = 0f, float offsetY = 8f,
        int? shadowZIndex = null, bool syncGridPosition = true, bool removeHostOnDispose = false, bool pebble = false,
        bool fixedDark = false)
    {
        if (!Ui.IsClay) return null;
        if (Bindings.TryGetValue(target, out var existing)) return existing;

        var shadowHost = new Border
        {
            IsHitTestVisible = false,
            HorizontalAlignment = target.HorizontalAlignment,
            VerticalAlignment = target.VerticalAlignment,
            Margin = target.Margin,
            Tag = KeepGeometryTag,
            CornerRadius = new(cornerRadius),
            RenderTransform = new TranslateTransform()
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

        var binding = new ShadowBinding(shadowHost, target, cornerRadius, tinted, blurRadius, offsetX, offsetY, removeHostOnDispose, isChrome, pebble, fixedDark);
        Bindings.AddOrUpdate(target, binding);
        return binding;
    }

    /// <summary>Wraps a card/control in a non-clipping Grid containing a behind-the-element DropShadow host.</summary>
    public static Grid WrapCardWithShadow(FrameworkElement card, float cornerRadius = -1,
        bool isChrome = false, bool tinted = false, float blurRadius = 18f, float offsetY = 7f, bool pebble = false,
        bool fixedDark = false)
    {
        if (cornerRadius < 0) cornerRadius = (float)ContainerRadius;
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
        AttachSiblingShadow(wrapper, card, cornerRadius, isChrome, tinted, blurRadius, 0f, offsetY, syncGridPosition: false, pebble: pebble, fixedDark: fixedDark);
        if (card is ButtonBase button && PressedBindings.TryGetValue(button, out var pressed)) pressed.Sync();
        return wrapper;
    }

    public static FrameworkElement WrapControl(ButtonBase control, bool tinted = false)
    {
        if (!Ui.IsClay) return control;
        var host = WrapCardWithShadow(control, (float)PillRadius, tinted: tinted, blurRadius: 12f, offsetY: 5f);
        Ui.Bind(host, UIElement.VisibilityProperty, control, nameof(control.Visibility));
        return host;
    }

    /// <summary>Applies the molded panel recipe to the native dialog surface.</summary>
    public static void StyleDialog(ContentDialog dialog, bool tinted = false, string? explicitBackgroundHex = null)
    {
        if (!Ui.IsClay) return;
        var p = EffectivePalette(tinted);
        var bgBrush = MoldedFill(explicitBackgroundHex ?? p.Surface, tinted);
        var borderBrush = HighlightBorder(tinted);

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

    public static UIElement? TryGetShadowHost(FrameworkElement? element) =>
        element != null && Bindings.TryGetValue(element, out var b) && !b.Disposed ? b.ShadowHost : null;

    internal static ShadowBinding? TryGetShadowBinding(FrameworkElement? element) =>
        element != null && Bindings.TryGetValue(element, out var b) && !b.Disposed ? b : null;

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
        private readonly bool isChrome, pebble, fixedDark;
        private float cornerRadius;
        private ClayTint? tintSnapshot;
        private bool tinted, isPressed, debossed;
        private bool waitingForSlot, retryQueued, compositionFailed;
        private IDisposable? lease;
        private ContainerVisual? layers;
        private readonly List<(SpriteVisual Visual, DropShadow? Shadow)> drops = [];
        private CompositionColorBrush? maskColorBrush;
        private CompositionRoundedRectangleGeometry? rectGeo;
        private CompositionSpriteShape? shape;
        private ShapeVisual? shapeVisual;
        private CompositionVisualSurface? visualSurface;
        private CompositionSurfaceBrush? maskBrush;

        private readonly long visToken, enabledToken;
        private readonly SizeChangedEventHandler sizedHandler;
        private readonly RoutedEventHandler loadedHandler, unloadedHandler;

        public bool Disposed { get; private set; }
        public bool HasVisualShadow => lease != null && !debossed;
        public Color CurrentColor { get; private set; }
        public UIElement ShadowHost => shadowHost;

        public ShadowBinding(Border shadowHost, FrameworkElement target, float cornerRadius, bool tinted,
            float blurRadius, float offsetX, float offsetY, bool removeHostOnDispose, bool isChrome, bool pebble, bool fixedDark = false)
        {
            this.shadowHost = shadowHost;
            this.target = target;
            this.cornerRadius = cornerRadius;
            this.tinted = tinted;
            this.fixedDark = fixedDark;
            tintSnapshot = tinted && !fixedDark ? activeTint : null;
            this.blurRadius = blurRadius;
            this.offsetX = offsetX;
            this.offsetY = offsetY;
            this.removeHostOnDispose = removeHostOnDispose;
            this.isChrome = isChrome;
            this.pebble = pebble;

            sizedHandler = (_, _) => Sync();
            loadedHandler = (_, _) => { compositionFailed = false; Sync(); };
            unloadedHandler = (_, _) => { StopWaiting(); ReleaseVisuals(); };
            target.SizeChanged += sizedHandler;
            target.Loaded += loadedHandler;
            target.Unloaded += unloadedHandler;
            visToken = target.RegisterPropertyChangedCallback(UIElement.VisibilityProperty, (_, _) => Sync());
            if (pebble)
                enabledToken = target.RegisterPropertyChangedCallback(Control.IsEnabledProperty, (_, _) => Sync());
            Ui.OnRelease(target, Dispose);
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
            var nextTint = nextTinted && !fixedDark ? activeTint : null;
            if (Disposed || (tinted == nextTinted && Equals(tintSnapshot, nextTint))) return;
            tinted = nextTinted;
            tintSnapshot = nextTint;
            Sync();
        }

        public void SetCornerRadius(float radius)
        {
            if (Disposed || MathF.Abs(cornerRadius - radius) < .25f) return;
            cornerRadius = radius;
            Sync();
        }

        public void SetPressed(bool pressed)
        {
            if (Disposed || isPressed == pressed) return;
            isPressed = pressed;
            Sync();
        }

        public void SetDebossed(bool selected)
        {
            if (Disposed || debossed == selected) return;
            debossed = selected;
            Sync();
        }

        public void SyncPlacement() => Sync();

        private void StopWaiting()
        {
            if (!waitingForSlot) return;
            waitingForSlot = false;
            Budget.SlotFreed -= RetryWhenSlotFrees;
        }

        private void RetryWhenSlotFrees()
        {
            if (retryQueued || !Budget.HasRoom(isChrome)) return;
            // Let Unloaded/visibility callbacks finish before another binding uses the released slot.
            retryQueued = target.DispatcherQueue.TryEnqueue(() =>
            {
                retryQueued = false;
                if (waitingForSlot && Budget.HasRoom(isChrome)) Sync();
            });
        }

        private void EnsureVisuals()
        {
            System.Diagnostics.Debug.Assert(target.DispatcherQueue.HasThreadAccess);
            if (lease != null || compositionFailed) return;
            lease = Budget.TryAcquire(isChrome);
            if (lease == null)
            {
                if (!waitingForSlot)
                {
                    waitingForSlot = true;
                    Budget.SlotFreed += RetryWhenSlotFrees;
                }
                return;
            }
            StopWaiting();

            var compositor = ElementCompositionPreview.GetElementVisual(shadowHost).Compositor;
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

            layers = compositor.CreateContainerVisual();
            int count = pebble ? 3 : 2;
            for (int i = 0; i < count; i++)
            {
                var sprite = compositor.CreateSpriteVisual();
                drops.Add((sprite, null));
                var shadow = compositor.CreateDropShadow();
                drops[i] = (sprite, shadow);
                shadow.Mask = maskBrush;
                sprite.Shadow = shadow;
                layers.Children.InsertAtTop(sprite);
            }
            ElementCompositionPreview.SetElementChildVisual(shadowHost, layers);
        }

        private void ApplyShadowAppearance()
        {
            var t = EffectiveTokens(tinted, fixedDark);
            CurrentColor = ShadowColor(tinted, fixedDark);
            double depth = pebble ? 1.6 : 1;
            var edge = (TranslateTransform)shadowHost.RenderTransform;
            if (lease == null)
            {
                edge.Y = isPressed ? 0 : 2 * depth;
                shadowHost.BorderThickness = new(Rim);
                shadowHost.BorderBrush = Gradient(true, (0, Colors.Transparent), (.45, Colors.Transparent), (1, CurrentColor));
            }
            else
            {
                edge.Y = 0;
                shadowHost.BorderThickness = new(0);
                shadowHost.BorderBrush = null;
            }
            if (layers != null) layers.IsVisible = !isPressed;

            void Paint(DropShadow shadow, Color color, double blur, double x, double y)
            {
                shadow.Color = WithAlpha(color, 255);
                shadow.Opacity = color.A / 255f;
                shadow.BlurRadius = (float)(blur * depth);
                shadow.Offset = new((float)x, (float)(y * depth), 0);
            }
            if (drops.Count == 0) return;
            Paint(drops[0].Shadow!, Drop(t.DropAmbient, tinted, fixedDark), blurRadius, offsetX, offsetY);
            Paint(drops[1].Shadow!, CurrentColor, 3, 0, 2);
            if (pebble) Paint(drops[2].Shadow!, ArtistThemes.Color(t.Pebble.Bounce), 15, 0, 6);
        }

        public void Sync()
        {
            if (Disposed) return;
            bool visible = target.IsLoaded && target.Visibility == Visibility.Visible && !debossed
                && (!pebble || target is Control { IsEnabled: true });
            shadowHost.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
            if (!visible)
            {
                StopWaiting();
                ReleaseVisuals();
                return;
            }
            double width = target.ActualWidth, height = target.ActualHeight;
            if (width <= 1 || height <= 1)
            {
                StopWaiting();
                ReleaseVisuals();
                return;
            }
            shadowHost.HorizontalAlignment = target.HorizontalAlignment;
            shadowHost.VerticalAlignment = target.VerticalAlignment;
            shadowHost.Margin = target.Margin;
            shadowHost.Width = width;
            shadowHost.Height = height;
            if (!pebble)
            {
                double explicitRadius = target switch
                {
                    Control { CornerRadius.TopLeft: > 0 and var r } when r < PillRadius => r,
                    Border { CornerRadius.TopLeft: > 0 and var r } when r < PillRadius => r,
                    _ => 0
                };
                if (explicitRadius > 0)
                    cornerRadius = (float)explicitRadius;
            }
            shadowHost.CornerRadius = new(Math.Min(cornerRadius, Math.Min(width, height) / 2));

            try
            {
                EnsureVisuals();
                ApplyShadowAppearance();
                if (rectGeo == null || shapeVisual == null || visualSurface == null) return;
                var size = new Vector2((float)width, (float)height);
                float radius = MathF.Min(cornerRadius, MathF.Min(size.X, size.Y) * .5f);
                rectGeo.Size = size;
                rectGeo.CornerRadius = new(radius);
                shapeVisual.Size = size;
                visualSurface.SourceSize = size;
                foreach (var (sprite, _) in drops) sprite.Size = size;
            }
            catch (Exception error) when (lease != null)
            {
                compositionFailed = true;
                ReleaseVisuals();
                ApplyShadowAppearance();
                SessionLog.Write("clay.shadow", "fallback", error: error);
            }
        }

        private void ReleaseVisuals()
        {
            if (lease is not { } owned) return;
            lease = null;
            // Teardown can also fail when the compositor has lost its device. Return the slot regardless.
            static void Clean(Action action) { try { action(); } catch { } }
            static void Close(CompositionObject? item) { if (item != null) Clean(item.Dispose); }
            Clean(() => ElementCompositionPreview.SetElementChildVisual(shadowHost, null));
            if (layers != null) Clean(() => layers.Children.RemoveAll());
            foreach (var (sprite, shadow) in drops)
            {
                Clean(() => sprite.Shadow = null);
                if (shadow != null) Clean(() => shadow.Mask = null);
                Close(sprite);
                Close(shadow);
            }
            drops.Clear();
            Close(layers); layers = null;
            Close(maskBrush); maskBrush = null;
            Close(visualSurface); visualSurface = null;
            Close(shapeVisual); shapeVisual = null;
            Close(shape); shape = null;
            Close(rectGeo); rectGeo = null;
            Close(maskColorBrush); maskColorBrush = null;
            owned.Dispose();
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
            if (pebble) target.UnregisterPropertyChangedCallback(Control.IsEnabledProperty, enabledToken);
            StopWaiting();
            ReleaseVisuals();
            if (removeHostOnDispose && shadowHost.Parent is Panel panel) panel.Children.Remove(shadowHost);
        }
    }
}
