using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;

namespace Openfy.Windows.Views;

/// <summary>The library over the own profile, to choose what to share. The profile stays mounted behind it.</summary>
public sealed partial class MainWindow
{
    private ProfileBrushes? shareColors;
    private ProfileBrushes? FormColors => shareColors ?? drawerColors;

    private void ShowShareSheet(FriendsView state)
    {
        var content = new StackPanel { Spacing = 14, Padding = new(22, 20, 22, 26) };
        var scroll = new ScrollViewer { Content = content, HorizontalScrollMode = ScrollMode.Disabled,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        var dim = new Border { Background = Ui.Brush(ShareShade) };
        dim.Tapped += (_, _) => FriendsCommand("back");
        shareSheet = new Border { Child = scroll, CornerRadius = new(Ui.IsMinimal ? 4 : Ui.IsClay ? ClayVisuals.ContainerRadius : 20), MaxWidth = 620,
            MaxHeight = ShareHeightLimit, MinHeight = Math.Min(360, ShareHeightLimit), Margin = new(24), VerticalAlignment = VerticalAlignment.Center,
            Shadow = new Microsoft.UI.Xaml.Media.ThemeShadow(), Translation = new(0, 0, 32) };
        shareLayer = new Grid { Children = { dim, shareSheet }, TabFocusNavigation = KeyboardNavigationMode.Cycle };
        AutomationProperties.SetAutomationId(shareLayer, "friends.share");
        shareLayer.KeyDown += (_, e) =>
        {
            if (e.Key != global::Windows.System.VirtualKey.Escape) return;
            e.Handled = true;
            FriendsCommand("back");
        };
        Grid.SetRowSpan(shareLayer, Math.Max(1, root.RowDefinitions.Count));
        Canvas.SetZIndex(shareLayer, 60);
        PaintShareSheet();
        root.Children.Add(shareLayer);
        ApplyWindowCaption();
        nativeForm = new NativeForm(this, "share", content);
        nativeForm.Show(state);
        if (friendsForms.TryGetValue("share", out var form)) nativeForm.Apply(form);
        scroll.IsTabStop = true;
        scroll.Loaded += (_, _) => scroll.Focus(FocusState.Programmatic);
    }

    private void PaintShareSheet()
    {
        if (shareSheet == null) return;
        if (profilePalette == null) { shareSheet.Background = Ui.Brush(Ui.P.Surface); return; }
        shareColors ??= new ProfileBrushes();
        shareColors.Apply(profilePalette);
        shareSheet.Background = Ui.Brush(profilePalette["--of-surface"]);
        shareSheet.RequestedTheme = profileLight ? ElementTheme.Light : ElementTheme.Dark;
    }
}
