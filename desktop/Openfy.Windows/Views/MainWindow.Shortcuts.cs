using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Openfy.Core;
using Openfy.Windows.Services;

namespace Openfy.Windows.Views;

/// <summary>Keyboard shortcuts, the mouse side buttons and the Back/Forward history of the main window.</summary>
public sealed partial class MainWindow
{
    private NavigationHistory history = new();
    /// <summary>Set by the player bar: the same toggles as its Letras and Cola buttons.</summary>
    private Action? toggleLyricsPanel, toggleQueuePanel;

    private void AttachShortcuts()
    {
        System.ComponentModel.PropertyChangedEventHandler pageChanged = (_, args) => { if (args.PropertyName == nameof(model.Page)) history.Visit(model.Route); };
        Subscribe(() => model.PropertyChanged += pageChanged, () => model.PropertyChanged -= pageChanged);
        history.Visit(model.Route);
        // Preview (tunnelling) so lists and sliders do not swallow the modified arrows before the window sees them.
        KeyEventHandler previewKeyDown = (_, args) => {
            if (recapOverlay != null || shareLayer != null || args.OriginalSource is WebView2) return;
            if (socialOpen && args.Key == global::Windows.System.VirtualKey.Escape && friendsSearch != null && ReferenceEquals(args.OriginalSource, friendsSearch) &&
                !args.KeyStatus.WasKeyDown && Microsoft.UI.Xaml.Media.VisualTreeHelper.GetOpenPopupsForXamlRoot(root.XamlRoot).Count == 0) {
                args.Handled = Run("close");
                return;
            }
            if (ShortcutKeys.Command(args, root.XamlRoot) is { } command && Run(command)) args.Handled = true;
        };
        PointerEventHandler pointerPressed = (_, args) => {
            if (recapOverlay != null || shareLayer != null || args.OriginalSource is WebView2) return;
            if (ShortcutKeys.Command(args, root) is { } command && Run(command)) args.Handled = true;
        };
        root.PreviewKeyDown += previewKeyDown;
        root.AddHandler(UIElement.PointerPressedEvent, pointerPressed, true);
        detach.Add(() => {
            root.PreviewKeyDown -= previewKeyDown;
            root.RemoveHandler(UIElement.PointerPressedEvent, pointerPressed);
        });
    }

    private bool Run(string command)
    {
        if (command == "close" && (lyricsVisible || queueVisible)) {
            queueVisible = lyricsVisible = model.LyricsVisible = false;
            BuildSide();
            return true;
        }
        if (socialOpen && command is "back" or "forward" or "close") {
            if (command == "forward") FriendsCommand("forward");
            else if (friendsRoute is "" or "friends") DismissFriendsPanel();
            else FriendsCommand("back");
            return true;
        }
        if (ShortcutKeys.RunPlayback(model, command)) return true;
        switch (command)
        {
            case "big-picture": if (model.Current == null) return false; openPlayer("fullscreen"); return true;
            case "queue": if (toggleQueuePanel == null) return false; toggleQueuePanel(); return true;
            case "lyrics": if (model.Current == null || toggleLyricsPanel == null) return false; toggleLyricsPanel(); return true;
            case "search": search.Focus(FocusState.Keyboard); search.SelectAll(); return true;
            case "back": return Replay(history.Back());
            case "forward": return Replay(history.Forward());
            default: return false;
        }
    }

    /// <summary>The Ajustes list, the same as the web's ShortcutGuide.</summary>
    private void ShortcutSettings()
    {
        var section = SettingsSection();
        var note = Ui.Muted(I18n.T("shortcuts.note"), 12); note.Margin = new(0, 0, 0, 12); section.Children.Add(note);
        for (int index = 0; index < Shortcuts.Guide.Length; index++)
        {
            var (keys, label) = Shortcuts.Guide[index];
            if (index > 0) section.Children.Add(SectionDivider());
            var row = new Grid { Padding = new(0, 11, 0, 11), ColumnSpacing = 16 };
            row.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) }); row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            var name = Ui.Text(label, 13); name.VerticalAlignment = VerticalAlignment.Center; row.Children.Add(name);
            var caps = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
            var groups = keys.Split(" · ");
            for (int group = 0; group < groups.Length; group++)
            {
                if (group > 0) caps.Children.Add(KeyText(I18n.T("shortcuts.or")));
                var parts = groups[group].Split(" + ");
                for (int part = 0; part < parts.Length; part++)
                {
                    if (part > 0) caps.Children.Add(KeyText("+"));
                    caps.Children.Add(new Border { Padding = new(7, 3, 7, 3), MinWidth = 24, CornerRadius = new(6), BorderThickness = new(1, 1, 1, 2), BorderBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x1F)), Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0F)), Child = new TextBlock { Text = parts[part], FontSize = 11, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Ui.Brush(Ui.P.TextSoft), HorizontalAlignment = HorizontalAlignment.Center } });
                }
            }
            AutomationProperties.SetName(row, label + ": " + keys.Replace(" · ", $" {I18n.T("shortcuts.or")} "));
            Grid.SetColumn(caps, 1); row.Children.Add(caps); section.Children.Add(row);
        }
        static TextBlock KeyText(string text) { var block = Ui.Muted(text, 11); block.VerticalAlignment = VerticalAlignment.Center; return block; }
    }

    private bool Replay(string? route)
    {
        if (route == null) return false;
        _ = model.RunAsync(() => model.NavigateRouteAsync(route));
        return true;
    }
}
