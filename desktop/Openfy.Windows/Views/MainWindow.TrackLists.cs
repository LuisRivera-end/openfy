using System.Collections.ObjectModel;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Openfy.Windows.ViewModels;
using Openfy.Core;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private readonly Dictionary<ObservableCollection<SongRow>, (ListView View, long Used)> trackTables = new();
    private long trackTableClock;
    private readonly SolidColorBrush artistTrackText = Ui.Brush("#FFFFFF");
    private readonly SolidColorBrush artistTrackSurface = Ui.Brush(PendingArtistTheme.Surface);
    private readonly SolidColorBrush defaultTrackNumber = Ui.Brush(Ui.P.TextFaint);
    private readonly SolidColorBrush defaultTrackDetail = Ui.Brush(Ui.P.TextSubtle);
    private readonly SolidColorBrush defaultTrackPlays = Ui.Brush(Ui.P.Text);
    private readonly SolidColorBrush defaultTrackHeading = Ui.Brush(Ui.P.TextMuted);
    private static readonly string[] ArtistTrackBackgroundKeys = ["ListViewItemBackgroundPointerOver", "ListViewItemBackgroundSelected", "ListViewItemBackgroundSelectedPointerOver", "ListViewItemBackgroundPressed", "ListViewItemBackgroundSelectedPressed"];
    private static readonly string[] TrackHeadingStateKeys = ["ButtonBackgroundPointerOver", "ButtonBackgroundPressed", "ButtonForegroundPointerOver", "ButtonForegroundPressed"];
    private static readonly int[] HiddenArtistTrackColumns = [3, 5, 7, 8];
    private static readonly int[] HiddenAlbumTrackColumns = [4, 5];
    private static readonly int[] HiddenCompactAlbumTrackColumns = [3, 4, 5, 6, 7, 8];

    private void ApplyPageTrackStyle()
    {
        bool profile = model.Page == "artist";
        bool album = AlbumSurfacePage;
        trackNumberHeading.Foreground = album ? albumMuted : ArtistSurfacePage ? artistTrackText : defaultTrackHeading;
        trackSection.MinWidth = album ? CompactAlbum ? 0 : 630 : profile ? 480 : 1040;
        trackSection.Width = Math.Max(trackSection.MinWidth, trackScroll.ActualWidth);
        LayoutTrackColumns(trackTableHeading);
        trackTableHeading.Height = album ? 36 : 42;
        trackTableHeading.Visibility = CompactAlbum ? Visibility.Collapsed : Visibility.Visible;
        trackTableHeading.BorderBrush = Ui.IsMinimal ? frameEdge : album ? albumTrackSurface : Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D));
        foreach (var button in trackTableHeading.Children.OfType<Button>())
        {
            if (Ui.IsMinimal)
            {
                button.Foreground = frameMuted;
                MinimalVisuals.ButtonStates(button, frameSurfaceHover, frameSurfacePressed, text: frameText);
                MinimalVisuals.Focus(button, color: topbarFocusBorder);
            }
            else if (album)
            {
                button.Foreground = albumMuted;
                button.MinHeight = 0;
                button.HorizontalContentAlignment = Grid.GetColumn(button) == 2 ? HorizontalAlignment.Right : HorizontalAlignment.Left;
                StateBrushes.Of(button)?
                    .Follow(frameSurfaceHover, "ButtonBackgroundPointerOver")
                    .Follow(frameSurfacePressed, "ButtonBackgroundPressed")
                    .Follow(albumPrimary, "ButtonForegroundPointerOver", "ButtonForegroundPressed");
                AlbumFocus(button);
            }
            else if (ArtistSurfacePage)
            {
                button.Foreground = artistTrackText;
                button.MinHeight = 44;
                button.HorizontalContentAlignment = HorizontalAlignment.Left;
                StateBrushes.Of(button)?
                    .Follow(artistTrackSurface, "ButtonBackgroundPointerOver", "ButtonBackgroundPressed")
                    .Follow(artistTrackText, "ButtonForegroundPointerOver", "ButtonForegroundPressed");
                ArtistFocus(button);
            }
            else
            {
                button.Foreground = defaultTrackHeading;
                button.MinHeight = 44;
                button.HorizontalContentAlignment = HorizontalAlignment.Left;
                StateBrushes.Of(button)?.Reset(TrackHeadingStateKeys);
                ClearAlbumFocus(button);
            }
        }
        artistTrackSurface.Color = ArtistThemes.Color((artistTheme ?? PendingArtistTheme).Surface);
        StateBrushes.Refresh();
        if (tracks.ItemsPanelRoot is not Panel panel) return;
        foreach (var item in panel.Children.OfType<ListViewItem>())
            if (item.ContentTemplateRoot is Grid grid) StyleTrackRow(item, grid);
    }

    private void StyleTrackRow(SelectorItem item, Grid grid)
    {
        bool artist = ArtistSurfacePage, album = AlbumSurfacePage;
        bool wasAlbum = grid.Tag is "album" or "compactAlbum";
        LayoutTrackColumns(grid);
        if (album || wasAlbum)
        {
            grid.Height = TrackRowHeight;
            grid.Padding = album ? new(12, 0, 12, 0) : new(12, 8, 12, 8);
            grid.BorderBrush = album ? albumTrackSurface : null;
            grid.BorderThickness = album ? new(0, 0, 0, 1) : new(0);
            item.MinHeight = TrackRowHeight;
            if (album) AlbumFocus(item); else ClearAlbumFocus(item);
            if (grid.FindName("TrackCoverSlot") is ContentControl cover && cover.Parent is Grid titleCell)
            {
                cover.Visibility = album ? Visibility.Collapsed : Visibility.Visible;
                titleCell.ColumnDefinitions[0].Width = new(album ? 0 : 44);
                titleCell.ColumnSpacing = album ? 0 : 12;
            }
            if (!album)
            {
                if (!Ui.IsClay)
                {
                    grid.Background = null;
                    if (grid.FindName("TrackActiveBar") is Border bar) bar.Visibility = Visibility.Collapsed;
                    AutomationProperties.SetItemStatus(item, "");
                }
                if (grid.FindName("TrackActiveIcon") is FontIcon icon) icon.Visibility = Visibility.Collapsed;
                if (grid.FindName("TrackActiveEq") is Border eq) { eq.Visibility = Visibility.Collapsed; MotionUi.UpdateEqualizer(eq, false, false, default); }
                if (grid.FindName("TrackNumber") is TextBlock number) number.Visibility = Visibility.Visible;
                if (grid.FindName("TrackSecondaryArtist") is TextBlock secondary) secondary.Visibility = Visibility.Collapsed;
            }
        }
        // Recycled containers carry these overrides from page to page (artist → album reuses the same list): they are
        // registered when the container is created (ChoosingItemContainer) and the row buttons declare theirs in the
        // template, so styling a row only recolours them.
        var rowStates = StateBrushes.Of(item) ?? StateBrushes.Register(item, ArtistTrackBackgroundKeys);
        if (Ui.IsMinimal)
        {
            grid.Height = item.MinHeight = TrackRowHeight;
            rowStates.Follow(frameSurfaceHover, "ListViewItemBackgroundPointerOver", "ListViewItemBackgroundSelectedPointerOver")
                .Follow(frameSurfacePressed, "ListViewItemBackgroundPressed", "ListViewItemBackgroundSelectedPressed")
                .Set(Microsoft.UI.Colors.Transparent, "ListViewItemBackgroundSelected");
            MinimalVisuals.Focus(item, inward: true, color: topbarFocusBorder);
        }
        else if (album || artist) rowStates.Follow(album ? albumTrackSurface : artistTrackSurface, ArtistTrackBackgroundKeys);
        else rowStates.Reset(ArtistTrackBackgroundKeys);
        foreach (var text in grid.Children.OfType<TextBlock>())
        {
            text.Foreground = album ? albumMuted : artist ? artistTrackText : text.Name == "TrackNumber" ? defaultTrackNumber : Grid.GetColumn(text) == 7 ? defaultTrackPlays : defaultTrackDetail;
            if (Grid.GetColumn(text) == 2 && (album || wasAlbum))
                Microsoft.UI.Xaml.Documents.Typography.SetNumeralAlignment(text, album ? FontNumeralAlignment.Tabular : FontNumeralAlignment.Normal);
        }
        if (grid.FindName("TrackTitle") is TextBlock title) {
            if (album || artist) title.Foreground = album ? albumPrimary : artistTrackText;
            else title.ClearValue(TextBlock.ForegroundProperty);
        }
        foreach (var slot in grid.Children.OfType<ContentControl>())
            if (slot.Content is TrackLink link)
            {
                link.SetPageForeground(album ? albumMuted : artist ? artistTrackText : null);
                if (album) AlbumFocus(link); else if (wasAlbum) ClearAlbumFocus(link);
            }
        foreach (var button in grid.Children.OfType<Button>())
        {
            var buttonStates = StateBrushes.Adopt(button, AlbumButtonStateKeys);
            string overlay = album || artist ? "#FFFFFF" : Ui.P.Overlay;
            buttonStates
                .Set(ArtistThemes.Color(ThemePalette.WithAlpha(overlay, 0x18)), "ButtonBackgroundPointerOver")
                .Set(ArtistThemes.Color(ThemePalette.WithAlpha(overlay, 0x26)), "ButtonBackgroundPressed");
            if (Ui.IsMinimal)
            {
                button.CornerRadius = new(MinimalVisuals.ControlRadius);
                buttonStates.Follow(frameSurfaceHover, "ButtonBackgroundPointerOver").Follow(frameSurfacePressed, "ButtonBackgroundPressed");
                MinimalVisuals.Focus(button, inward: true, color: topbarFocusBorder);
            }
            else if (album) AlbumFocus(button);
            else if (wasAlbum) ClearAlbumFocus(button);
        }
        if (album) StyleAlbumTrackState(item, grid);
        else if (Ui.IsMinimal) StyleMinimalTrackState(item, grid, artist);
        else if (Ui.IsClay) StyleClayTrackState(item, grid, album: false, artist);
    }

    private void StyleClayTrackState(SelectorItem item, Grid grid, bool album, bool artist)
    {
        bool current = item.Content is SongRow song && model.Current?.Key == song.Key;
        bool tinted = album || artist;
        string accentHex = tinted && ThemeStartup.Light ? ClayVisuals.DarkPalette.Accent : Ui.P.Accent;
        if (!album)
        {
            grid.Background = current
                ? (tinted ? frameSurface : Ui.Brush(ThemePalette.WithAlpha(accentHex, 0x1A)))
                : null;
            AutomationProperties.SetItemStatus(item, current ? "Pista actual" : "");
        }
        if (grid.FindName("TrackActiveBar") is Border bar)
        {
            bar.Background = Ui.Brush(accentHex);
            bar.Visibility = current ? Visibility.Visible : Visibility.Collapsed;
        }
    }

    private void StyleMinimalTrackState(SelectorItem item, Grid grid, bool tinted)
    {
        bool current = item.Content is SongRow song && model.Current?.Key == song.Key;
        var accent = Ui.Brush((tinted ? MinimalVisuals.Dark : Ui.P).Accent);
        grid.Background = null;
        grid.BorderBrush = frameEdge;
        grid.BorderThickness = new(0, 0, 0, MinimalVisuals.Pixel(grid));
        AutomationProperties.SetItemStatus(item, current ? "Pista actual" : "");
        if (grid.FindName("TrackTitle") is TextBlock title)
        {
            title.Foreground = current ? accent : tinted ? frameText : defaultTrackPlays;
            title.FontWeight = current ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
        }
        if (grid.FindName("TrackActiveBar") is Border bar)
        {
            bar.Background = accent;
            bar.Visibility = current ? Visibility.Visible : Visibility.Collapsed;
        }
        if (grid.FindName("TrackNumber") is TextBlock number)
        {
            number.Visibility = current ? Visibility.Collapsed : Visibility.Visible;
            number.Foreground = frameMuted;
        }
        if (grid.FindName("TrackActiveEq") is Border eq)
        {
            eq.Visibility = current ? Visibility.Visible : Visibility.Collapsed;
            if (current && eq.Child == null)
            {
                var icon = Ui.Icon("equalizer", 14);
                Ui.Tint(icon, accent);
                eq.Child = icon;
            }
            else if (eq.Child is FrameworkElement icon) Ui.Tint(icon, accent);
        }
    }

    private void StyleAlbumTrackState(SelectorItem item, Grid grid)
    {
        if (item.Content is not SongRow song) return;
        bool current = model.Current?.Key == song.Key;
        grid.Background = current ? albumTrackSurface : null;
        AutomationProperties.SetItemStatus(item, current ? "Pista actual" : "");
        if (Ui.IsClay) StyleClayTrackState(item, grid, album: true, artist: false);
        bool eqActive = !Ui.IsMinimal && current && MotionUi.RichMotion;
        var albumAccentHex = Ui.IsClay && ThemeStartup.Light ? ClayVisuals.DarkPalette.Accent : Ui.P.Accent;
        if (grid.FindName("TrackActiveIcon") is FontIcon icon)
        {
            icon.Visibility = !Ui.IsMinimal && current && !eqActive ? Visibility.Visible : Visibility.Collapsed;
            if (Ui.IsClay) icon.Foreground = Ui.Brush(albumAccentHex);
        }
        if (grid.FindName("TrackActiveEq") is Border eq)
        {
            eq.Visibility = eqActive ? Visibility.Visible : Visibility.Collapsed;
            if (!Ui.IsMinimal) MotionUi.UpdateEqualizer(eq, eqActive, model.Playing, ArtistThemes.Color(albumAccentHex));
        }
        if (grid.FindName("TrackNumber") is TextBlock number) number.Visibility = current ? Visibility.Collapsed : Visibility.Visible;
        if (grid.FindName("TrackDuration") is TextBlock duration)
            duration.Visibility = double.IsFinite(song.Duration) && song.Duration > 0 ? Visibility.Visible : Visibility.Collapsed;
        if (grid.FindName("TrackSecondaryArtist") is TextBlock secondary)
        {
            secondary.Text = song.Artist;
            secondary.Foreground = albumMuted;
            secondary.Visibility = CompactAlbum && song.Artist.Length > 0 && song.Artist != model.CatalogSubtitle ? Visibility.Visible : Visibility.Collapsed;
        }
        if (Ui.IsMinimal) StyleMinimalTrackState(item, grid, tinted: true);
        if (CompactAlbum)
            foreach (var button in grid.Children.OfType<Button>().Where(button => Grid.GetColumn(button) == 6))
                button.Visibility = Visibility.Collapsed;
    }

    private static void ClearAlbumFocus(FrameworkElement control)
    {
        control.ClearValue(FrameworkElement.FocusVisualPrimaryBrushProperty);
        control.ClearValue(FrameworkElement.FocusVisualPrimaryThicknessProperty);
        control.ClearValue(FrameworkElement.FocusVisualSecondaryThicknessProperty);
        control.ClearValue(FrameworkElement.FocusVisualMarginProperty);
    }

    private static readonly string[] AlbumButtonStateKeys = ["ButtonBackgroundPointerOver", "ButtonBackgroundPressed"];

    private static void ClearAlbumButtonStyle(Button button)
    {
        StateBrushes.Of(button)?.Reset(AlbumButtonStateKeys);
        ClearAlbumFocus(button);
    }

    private void LayoutTrackColumns(Grid grid)
    {
        bool profile = model.Page == "artist", album = AlbumSurfacePage, compact = CompactAlbum;
        string mode = compact ? "compactAlbum" : album ? "album" : profile ? "artist" : "";
        if ((grid.Tag as string ?? "") == mode) return;
        grid.Tag = mode;
        grid.ColumnSpacing = compact ? 4 : profile ? 8 : 12;
        grid.ColumnDefinitions[1].Width = new(profile ? 2.8 : 2, GridUnitType.Star);
        grid.ColumnDefinitions[2].Width = new(compact ? 42 : profile ? 54 : 64);
        int[] hidden = compact ? HiddenCompactAlbumTrackColumns : album ? HiddenAlbumTrackColumns : profile ? HiddenArtistTrackColumns : [];
        foreach (int column in HiddenCompactAlbumTrackColumns)
            grid.ColumnDefinitions[column].Width = hidden.Contains(column) ? new(0)
                : column is 3 or 4 ? new(1, GridUnitType.Star) : new(column == 5 ? 90 : column == 6 ? 38 : column == 7 ? 100 : 64);
        foreach (var child in grid.Children.OfType<FrameworkElement>())
            if (HiddenCompactAlbumTrackColumns.Contains(Grid.GetColumn(child)))
                child.Visibility = hidden.Contains(Grid.GetColumn(child)) ? Visibility.Collapsed : Visibility.Visible;
        if (!album && grid.FindName("TrackDuration") is TextBlock duration) duration.Visibility = Visibility.Visible;
    }

    private ListView CreateTrackList(ObservableCollection<SongRow> source)
    {
        var rows = new ListView { ItemsSource = source, IsItemClickEnabled = true, SelectionMode = ListViewSelectionMode.Single, Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x00)), HorizontalContentAlignment = HorizontalAlignment.Stretch, BorderThickness = new(0), Padding = new(0), MinHeight = 0 };
        rows.ItemContainerStyle = (Style)XamlReader.Load("""
        <Style xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="ListViewItem"><Setter Property="Padding" Value="0"/><Setter Property="Margin" Value="0"/><Setter Property="MinHeight" Value="67"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="CornerRadius" Value="6"/></Style>
        """);
        rows.ItemTemplate = (DataTemplate)XamlReader.Load($$"""
        <DataTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"><Grid Height="67" Padding="12,8" ColumnSpacing="12"><Grid.ColumnDefinitions><ColumnDefinition Width="28"/><ColumnDefinition Width="2*"/><ColumnDefinition Width="64"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="90"/><ColumnDefinition Width="38"/><ColumnDefinition Width="100"/><ColumnDefinition Width="64"/><ColumnDefinition Width="36"/></Grid.ColumnDefinitions>
        <Border x:Name="TrackActiveBar" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Width="{{(Ui.IsMinimal ? 2 : 3)}}" Height="32" CornerRadius="{{(Ui.IsMinimal ? "0" : "1.5")}}" HorizontalAlignment="Left" VerticalAlignment="Center" Margin="-10,0,0,0" Visibility="Collapsed" AutomationProperties.AccessibilityView="Raw"/>
        <TextBlock x:Name="TrackNumber" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" FontSize="11" Foreground="{{Ui.Xaml(Ui.P.TextFaint)}}" VerticalAlignment="Center"/>
        <FontIcon x:Name="TrackActiveIcon" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Glyph="&#xE768;" FontSize="12" Foreground="{{Ui.Xaml(Ui.P.Accent)}}" HorizontalAlignment="Left" Visibility="Collapsed" AutomationProperties.AccessibilityView="Raw"/>
        <Border x:Name="TrackActiveEq" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Width="14" Height="14" HorizontalAlignment="Left" VerticalAlignment="Center" Visibility="Collapsed" AutomationProperties.AccessibilityView="Raw"/>
        <Grid Grid.Column="1" ColumnSpacing="12"><Grid.ColumnDefinitions><ColumnDefinition Width="44"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><ContentControl x:Name="TrackCoverSlot" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Content="{Binding}" ContentTemplate="{StaticResource TrackCoverTemplate}" HorizontalContentAlignment="Stretch" VerticalContentAlignment="Stretch" IsTabStop="False"/><StackPanel Grid.Column="1" VerticalAlignment="Center" Spacing="2"><TextBlock x:Name="TrackTitle" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Text="{Binding Title}" FontSize="13" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="TrackSecondaryArtist" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" FontSize="11" TextTrimming="CharacterEllipsis" Visibility="Collapsed"/></StackPanel><ContentControl x:Name="DownloadIndicator" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Grid.Column="2" VerticalAlignment="Center" IsTabStop="False" Visibility="Collapsed"/></Grid>
        <TextBlock x:Name="TrackDuration" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Grid.Column="2" Text="{Binding Length}" FontSize="11" Foreground="{{Ui.Xaml(Ui.P.TextSubtle)}}" VerticalAlignment="Center" HorizontalAlignment="Right"/>
        <ContentControl x:Name="ArtistSlot" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Grid.Column="3" VerticalAlignment="Center" HorizontalContentAlignment="Stretch" IsTabStop="False"/>
        <ContentControl x:Name="AlbumSlot" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Grid.Column="4" VerticalAlignment="Center" HorizontalContentAlignment="Stretch" IsTabStop="False"/>
        <TextBlock Grid.Column="5" Text="{Binding Genre}" FontSize="11" Foreground="{{Ui.Xaml(Ui.P.TextSubtle)}}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
        <Button Grid.Column="6" Width="36" Height="36" MinWidth="0" MinHeight="0" Padding="0" Background="Transparent" BorderThickness="0" CornerRadius="18"><Button.Resources><SolidColorBrush xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" x:Key="ButtonBackgroundPointerOver" Color="{{Ui.Xaml(ThemePalette.WithAlpha(Ui.P.Overlay, 0x18))}}"/><SolidColorBrush xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" x:Key="ButtonBackgroundPressed" Color="{{Ui.Xaml(ThemePalette.WithAlpha(Ui.P.Overlay, 0x26))}}"/></Button.Resources></Button>
        <TextBlock Grid.Column="7" Text="{Binding Plays}" FontSize="12" Foreground="{{Ui.Xaml(Ui.P.Text)}}" VerticalAlignment="Center" HorizontalAlignment="Right"/>
        <TextBlock Grid.Column="8" Text="{Binding Minutes}" FontSize="11" Foreground="{{Ui.Xaml(Ui.P.TextSubtle)}}" VerticalAlignment="Center" HorizontalAlignment="Right"/>
        <Button Grid.Column="9" Width="36" Height="36" MinWidth="0" MinHeight="0" Padding="0" Background="Transparent" BorderThickness="0" CornerRadius="18"><Button.Resources><SolidColorBrush xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" x:Key="ButtonBackgroundPointerOver" Color="{{Ui.Xaml(ThemePalette.WithAlpha(Ui.P.Overlay, 0x18))}}"/><SolidColorBrush xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" x:Key="ButtonBackgroundPressed" Color="{{Ui.Xaml(ThemePalette.WithAlpha(Ui.P.Overlay, 0x26))}}"/></Button.Resources></Button>
        </Grid></DataTemplate>
        """);
        // Containers get their state brushes before they are templated; recycled ones arrive already registered.
        global::Windows.Foundation.TypedEventHandler<ListViewBase, ChoosingItemContainerEventArgs> choosingItemContainer = (_, args) => {
            if (args.ItemContainer != null) return;
            var container = new ListViewItem { Style = rows.ItemContainerStyle };
            StateBrushes.Register(container, ArtistTrackBackgroundKeys);
            if (Ui.IsMinimal) container.Resources["ListViewItemSelectionIndicatorBrush"] = MinimalVisuals.Clear;
            args.ItemContainer = container;
        };
        ItemClickEventHandler itemClick = (_, args) => _ = model.RunAsync(() => model.PlayAsync((SongRow)args.ClickedItem, source.ToArray(), model.ItemContext));
        global::Windows.Foundation.TypedEventHandler<ListViewBase, ContainerContentChangingEventArgs> containerChanging = PrepareTrack;
        global::Windows.Foundation.TypedEventHandler<UIElement, Microsoft.UI.Xaml.Input.ContextRequestedEventArgs> contextRequested = (_, args) => { var song = (args.OriginalSource as FrameworkElement)?.DataContext as SongRow ?? rows.SelectedItem as SongRow; if (song == null) return; SongMenu(song).ShowAt(args.OriginalSource as FrameworkElement ?? rows); args.Handled = true; };
        rows.ChoosingItemContainer += choosingItemContainer;
        rows.ItemClick += itemClick;
        rows.ContainerContentChanging += containerChanging;
        rows.ContextRequested += contextRequested;
        System.Collections.Specialized.NotifyCollectionChangedEventHandler changed = (_, _) => { if (ReferenceEquals(rows, tracks)) ResizeTracks(); };
        source.CollectionChanged += changed;
        ScrollViewer? observed = null;
        RoutedEventHandler loaded = (_, _) => { var scroll = Ui.Find<ScrollViewer>(rows); if (scroll != null && !ReferenceEquals(scroll, observed)) observed = scroll; };
        rows.Loaded += loaded;
        Ui.OnRelease(rows, () => {
            rows.ChoosingItemContainer -= choosingItemContainer;
            rows.ItemClick -= itemClick;
            rows.ContainerContentChanging -= containerChanging;
            rows.ContextRequested -= contextRequested;
            rows.Loaded -= loaded;
            source.CollectionChanged -= changed;
            rows.ItemsSource = null;
        });
        return rows;
    }
    private void SwitchTrackSource()
    {
        ListView next;
        if (trackTables.TryGetValue(model.Songs, out var cached)) next = cached.View;
        else {
            next = CreateTrackList(model.Songs); next.Visibility = Visibility.Collapsed;
            trackSection.Children.Add(next);
        }
        trackTables[model.Songs] = (next, ++trackTableClock);
        if (!ReferenceEquals(tracks, next)) { tracks.Visibility = Visibility.Collapsed; tracks = next; tracks.Visibility = Visibility.Visible; }
        ResizeTracks();
        if (trackTables.Count > 6) {
            var oldest = trackTables.MinBy(pair => pair.Value.Used); trackTables.Remove(oldest.Key); trackSection.Children.Remove(oldest.Value.View); Ui.ReleaseTree(oldest.Value.View);
        }
    }
}
