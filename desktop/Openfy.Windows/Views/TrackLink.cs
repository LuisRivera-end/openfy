using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;

namespace Openfy.Windows.Views;

/// <summary>Artist or album name that behaves as a link: no chrome, hand cursor, brighter and underlined on hover.
/// Long names are trimmed with an ellipsis and shown whole in a tooltip.
/// Without a target it stays plain text and lets clicks reach whatever is underneath.</summary>
public sealed class TrackLink : Button
{
    private readonly TextBlock text;
    private readonly Brush rest;
    private Brush? pageForeground;
    private readonly Brush hover = Ui.Brush(Ui.P.Text);
    private static readonly Brush LightHover = Ui.Brush("#FFFFFF");
    private readonly string action;
    private Action<Func<Task>>? open;
    private Func<Task>? target;
    private readonly PointerEventHandler entered, exited, canceled, captureLost;
    private readonly RoutedEventHandler gotFocus, lostFocus, clicked;
    private bool released;

    /// <param name="action">Accessible verb phrase for the destination, such as "Abrir artista".</param>
    public TrackLink(double fontSize, string foreground, string action, Action<Func<Task>> open)
    {
        this.action = action;
        this.open = open;
        rest = Ui.Brush(foreground);
        text = new TextBlock { FontSize = fontSize, Foreground = rest, TextTrimming = TextTrimming.CharacterEllipsis, TextWrapping = TextWrapping.NoWrap, MaxLines = 1 };
        Content = text; Padding = new Thickness(0); MinWidth = 0; MinHeight = 0; BorderThickness = new Thickness(0); CornerRadius = new CornerRadius(0);
        Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Scrim, 0x00)); HorizontalAlignment = HorizontalAlignment.Left; VerticalAlignment = VerticalAlignment.Center; HorizontalContentAlignment = HorizontalAlignment.Left;
        foreach (var key in new[] { "ButtonBackgroundPointerOver", "ButtonBackgroundPressed", "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed" }) Resources[key] = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Scrim, 0x00));
        ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.Hand);
        entered = (_, _) => Highlight(true);
        exited = (_, _) => Highlight(false);
        canceled = (_, _) => Highlight(false);
        captureLost = (_, _) => Highlight(false);
        gotFocus = (_, _) => Highlight(FocusState == FocusState.Keyboard);
        lostFocus = (_, _) => Highlight(false);
        clicked = (_, _) => { if (target != null) this.open?.Invoke(target); };
        PointerEntered += entered;
        PointerExited += exited;
        PointerCanceled += canceled;
        PointerCaptureLost += captureLost;
        GotFocus += gotFocus;
        LostFocus += lostFocus;
        Click += clicked;
    }

    internal void Release()
    {
        if (released) return;
        released = true;
        PointerEntered -= entered;
        PointerExited -= exited;
        PointerCanceled -= canceled;
        PointerCaptureLost -= captureLost;
        GotFocus -= gotFocus;
        LostFocus -= lostFocus;
        Click -= clicked;
        target = null;
        open = null;
        pageForeground = null;
        ToolTipService.SetToolTip(this, null);
        Content = null;
        var cursor = ProtectedCursor;
        ProtectedCursor = null;
        cursor?.Dispose();
    }

    public void Set(string name, Func<Task>? destination)
    {
        text.Text = name; target = destination;
        IsHitTestVisible = IsTabStop = destination != null;
        ToolTipService.SetToolTip(this, destination != null && !string.IsNullOrWhiteSpace(name) ? name : null);
        AutomationProperties.SetName(this, destination != null ? action + " " + name : name);
        Highlight(false);
    }

    public void SetPageForeground(Brush? foreground)
    {
        pageForeground = foreground;
        Highlight(FocusState == FocusState.Keyboard);
    }

    private void Highlight(bool on)
    {
        bool active = on && target != null;
        bool lightInk = pageForeground is SolidColorBrush b && b.Color.R + b.Color.G + b.Color.B > 384;
        text.Foreground = active ? (lightInk ? LightHover : hover) : pageForeground ?? rest;
        text.TextDecorations = active ? global::Windows.UI.Text.TextDecorations.Underline : global::Windows.UI.Text.TextDecorations.None;
    }
}
