using Openfy.Windows.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Openfy.Windows.ViewModels;
using Openfy.Core;
using Windows.Foundation;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private List<UIElement>? cachedFavorites;
    private Openfy.Core.Library? renderedFavoritesLibrary, cachedFavoritesLibrary;
    private Openfy.Core.ListeningStats? renderedFavoritesStatistics, cachedFavoritesStatistics;
    private string renderedFavoritesFilter = "", cachedFavoritesFilter = "";
    private Action? cachedFavoritesRefresh;
    private string FavoritesFilterKey() => System.Text.Json.JsonSerializer.Serialize(model.Filters, Openfy.Core.Contracts.Json);
    private static void SetCollectionButtonContent(Button button, string icon, string label)
    {
        var foreground = button.Foreground ?? Ui.Brush(Ui.P.Text);
        var symbol = Ui.Icon(icon, 18); Ui.Tint(symbol, foreground);
        var text = Ui.Text(label, 14, true); text.Foreground = foreground;
        button.Content = Ui.Row(symbol, text);
        button.HorizontalContentAlignment = HorizontalAlignment.Center;
        button.VerticalContentAlignment = VerticalAlignment.Center;
        button.Padding = new(16, 0, 16, 0); button.MinHeight = 44;
    }

    private static void RefreshCollectionButtonContent(Button button)
    {
        if (button.Content is StackPanel row)
        {
            var foreground = button.Foreground ?? Ui.Brush(Ui.P.Text);
            Ui.Tint(row, foreground);
            foreach (var text in row.Children.OfType<TextBlock>()) text.Foreground = foreground;
        }
    }

    private sealed partial class CollectionWrapPanel(double horizontalGap, double verticalGap) : Panel
    {
        protected override Size MeasureOverride(Size availableSize)
        {
            double x = 0, y = 0, height = 0, width = 0;
            foreach (var child in Children)
            {
                child.Measure(new Size(availableSize.Width, double.PositiveInfinity));
                var size = child.DesiredSize;
                if (x > 0 && x + size.Width > availableSize.Width) { y += height + verticalGap; x = 0; height = 0; }
                width = Math.Max(width, x + size.Width); x += size.Width + horizontalGap; height = Math.Max(height, size.Height);
            }
            return new Size(width, y + height);
        }

        protected override Size ArrangeOverride(Size finalSize)
        {
            double x = 0, y = 0, height = 0;
            var line = new List<(UIElement Child, double X, Size Size)>();
            void ArrangeLine()
            {
                foreach (var item in line)
                    item.Child.Arrange(new Rect(item.X, y + (height - item.Size.Height) / 2, item.Size.Width, item.Size.Height));
                line.Clear();
            }
            foreach (var child in Children)
            {
                var size = child.DesiredSize;
                if (x > 0 && x + size.Width > finalSize.Width) { ArrangeLine(); y += height + verticalGap; x = 0; height = 0; }
                line.Add((child, x, size)); x += size.Width + horizontalGap; height = Math.Max(height, size.Height);
            }
            ArrangeLine();
            return finalSize;
        }
    }

    private static FrameworkElement WrapActionButton(Button button, bool tinted) =>
        Ui.IsClay ? ClayVisuals.WrapCardWithShadow(button, (float)ClayVisuals.PillRadius, tinted: tinted, blurRadius: 12, offsetY: 5) : button;

    private Panel CollectionPlaybackControls(out Action refresh)
    {
        if (model.Page == "localartist") {
            var record = ArtistPlayButton(() => _ = model.RunAsync(() => model.PlayCollectionAsync(model.Songs.ToArray(), context: model.PageContext)), iconOnly: false);
            AutomationProperties.SetName(record, "Reproducir esta colección");
            var shuffle = Ui.Button("Aleatorio", () => _ = model.RunAsync(() => model.PlayCollectionAsync(model.Songs.ToArray(), true, model.PageContext)), "Reproducir esta colección en aleatorio");
            ArtistGlass(shuffle);
            SetCollectionButtonContent(shuffle, "shuffle", "Aleatorio");
            if (Ui.IsClay) RegisterClayTintRepaint(shuffle, () => { ClayVisuals.StyleButton(shuffle, tinted: true); shuffle.MinHeight = 44; RefreshCollectionButtonContent(shuffle); });
            refresh = () => { record.IsEnabled = model.Songs.Count > 0; shuffle.IsEnabled = model.Songs.Count > 1; };
            refresh();
            if (!Ui.IsClay) return Ui.Wrap(record, shuffle);
            return Ui.Wrap(
                ClayVisuals.WrapCardWithShadow(record, (float)ClayVisuals.PillRadius, tinted: true, blurRadius: 12, offsetY: 5),
                ClayVisuals.WrapCardWithShadow(shuffle, (float)ClayVisuals.PillRadius, tinted: true, blurRadius: 12, offsetY: 5));
        }
        var play = Ui.PrimaryButton("Reproducir", () => _ = model.RunAsync(() => model.PlayCollectionAsync(model.Songs.ToArray(), context: model.PageContext)));
        AutomationProperties.SetName(play, "Reproducir esta colección");
        var mix = Ui.Button("Aleatorio", () => _ = model.RunAsync(() => model.PlayCollectionAsync(model.Songs.ToArray(), true, model.PageContext)));
        AutomationProperties.SetName(mix, "Reproducir esta colección en aleatorio");
        if (AlbumSurfacePage)
        {
            // Tinted album pages stay dark, so light modes take their theme's dark accent family there, as the web does.
            var dark = ThemeStartup.Light || Ui.IsClay || Ui.IsMinimal ? Themes.Get(ThemeStartup.Theme, "dark") : null;
            if (dark is not null)
            {
                play.Background = Ui.Brush(dark.Accent);
                play.Resources["ButtonBackgroundPointerOver"] = Ui.Brush(dark.AccentHover);
                play.Resources["ButtonBackgroundPressed"] = Ui.Brush(dark.AccentPressed);
            }
            play.Foreground = Ui.Brush(dark?.OnAccent ?? "#09090B");
            play.Resources["ButtonForegroundPointerOver"] = play.Foreground;
            play.Resources["ButtonForegroundPressed"] = play.Foreground;
            StyleAlbumButton(mix);
            AlbumFocus(play);
            if (Ui.IsMinimal) MinimalVisuals.Play(play, MinimalVisuals.Dark);
            if (Ui.IsClay) ClayVisuals.StyleButton(play, tinted: true, accent: true);
        }
        SetCollectionButtonContent(play, "play", "Reproducir");
        SetCollectionButtonContent(mix, "shuffle", "Aleatorio");
        if (AlbumSurfacePage)
        {
            play.MinHeight = mix.MinHeight = 48;
            if (Ui.IsClay)
                RegisterClayTintRepaint(play, () => { ClayVisuals.StyleButton(play, tinted: true, accent: true); play.MinHeight = 48; RefreshCollectionButtonContent(play); });
        }
        refresh = () => { play.IsEnabled = mix.IsEnabled = model.Songs.Count > 0; };
        refresh();
        if (!Ui.IsClay) return Ui.Wrap(play, mix);
        return Ui.Wrap(
            ClayVisuals.WrapCardWithShadow(play, (float)ClayVisuals.PillRadius, tinted: AlbumSurfacePage, blurRadius: 12, offsetY: 5),
            ClayVisuals.WrapCardWithShadow(mix, (float)ClayVisuals.PillRadius, tinted: AlbumSurfacePage, blurRadius: 12, offsetY: 5));
    }

    private FrameworkElement CollectionToolbar(out Action refresh)
    {
        var toolbar = new Grid { ColumnSpacing = 12, RowSpacing = 10, Margin = new(0, 4, 0, 20) };
        toolbar.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        toolbar.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        toolbar.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        toolbar.RowDefinitions.Add(new() { Height = GridLength.Auto }); toolbar.RowDefinitions.Add(new() { Height = GridLength.Auto });
        var input = CatalogFilterInput(); input.MaxWidth = 400; input.HorizontalAlignment = HorizontalAlignment.Left;
        toolbar.Children.Add(input);
        bool artist = model.Page == "localartist";
        bool album = model.Page == "localalbum";
        var downloaded = new ToggleButton
        {
            IsChecked = model.Filters.Downloaded, MinHeight = 44, Padding = new(14, 0, 14, 0),
            CornerRadius = new(Ui.IsClay ? 22 : 12), VerticalContentAlignment = VerticalAlignment.Center,
            Background = Ui.Brush(Ui.IsClay ? Ui.P.Surface : ThemePalette.WithAlpha(Ui.P.Overlay, 0x0B)),
            BorderBrush = Ui.Brush(Ui.IsClay ? Ui.P.GlassBorder : ThemePalette.WithAlpha(Ui.P.Overlay, 0x10))
        };
        if (Ui.IsClay) ClayVisuals.StyleFocus(downloaded, tinted: artist || album);
        var label = Ui.Text("Solo descargadas", 14); var icon = Ui.Icon("download", 18); downloaded.Content = Ui.Row(icon, label);
        AutomationProperties.SetName(downloaded, "Solo descargadas");
        var count = Ui.Muted("", 12);
        count.VerticalAlignment = VerticalAlignment.Center;
        count.HorizontalAlignment = HorizontalAlignment.Right;
        count.TextAlignment = TextAlignment.Right;
        var downloadedStates = Ui.IsClay ? null : StateBrushes.Register(downloaded,
            "ToggleButtonBackgroundPointerOver", "ToggleButtonBackgroundPressed",
            "ToggleButtonBackgroundChecked", "ToggleButtonBackgroundCheckedPointerOver", "ToggleButtonBackgroundCheckedPressed",
            "ToggleButtonBorderBrushPointerOver", "ToggleButtonBorderBrushPressed",
            "ToggleButtonBorderBrushChecked", "ToggleButtonBorderBrushCheckedPointerOver", "ToggleButtonBorderBrushCheckedPressed");
        if (Ui.IsMinimal)
        {
            bool tinted = artist || album;
            var foreground = tinted ? frameText : Ui.Brush(Ui.P.Text);
            var border = tinted ? topbarControlBorder : Ui.Brush(Ui.P.GlassBorder);
            var selected = tinted ? frameText : Ui.Brush(Ui.P.ChipSelected);
            var hover = tinted ? frameSurfaceHover : Ui.Brush(Ui.P.Raised);
            var press = tinted ? frameSurfacePressed : hover;
            var clear = (Microsoft.UI.Xaml.Media.SolidColorBrush)MinimalVisuals.Clear;
            downloaded.Background = clear;
            downloaded.BorderThickness = new(1);
            downloaded.CornerRadius = new(MinimalVisuals.ControlRadius);
            downloadedStates!
                .Follow(hover, "ToggleButtonBackgroundPointerOver", "ToggleButtonBackgroundCheckedPointerOver")
                .Follow(press, "ToggleButtonBackgroundPressed", "ToggleButtonBackgroundCheckedPressed")
                .Follow(clear, "ToggleButtonBackgroundChecked")
                .Follow(border, "ToggleButtonBorderBrushPointerOver")
                .Follow(tinted ? minimalPressedOutline : border, "ToggleButtonBorderBrushPressed")
                .Follow(selected, "ToggleButtonBorderBrushChecked", "ToggleButtonBorderBrushCheckedPointerOver", "ToggleButtonBorderBrushCheckedPressed");
            label.Foreground = foreground; Ui.Tint(icon, foreground);
            MinimalVisuals.Focus(downloaded, color: tinted ? topbarFocusBorder : null);
            if (tinted && input is Grid wrapper && wrapper.Children[0] is TextBox inputBox)
            {
                count.Foreground = frameMuted;
                StyleTintedSearchBox(inputBox);
                if (wrapper.Children[1] is FrameworkElement searchIcon) Ui.Tint(searchIcon, frameMuted);
            }
        }
        else if (artist) {
            count.Foreground = Ui.Brush(ArtistSecondaryText);
            if (input is Grid { Children.Count: > 0 } artistWrapper && artistWrapper.Children[0] is TextBox artistSearch)
            {
                StyleTintedSearchBox(artistSearch);
                if (artistWrapper.Children.Count > 1 && artistWrapper.Children[1] is FrameworkElement artistSearchIcon)
                    Ui.Tint(artistSearchIcon, frameMuted);
                ArtistFocus(artistSearch);
            }
            if (!Ui.IsClay)
            {
                downloadedStates!
                    .Set(ArtistThemes.Color("#00000038"), "ToggleButtonBackgroundPointerOver")
                    .Set(ArtistThemes.Color("#0000004D"), "ToggleButtonBackgroundPressed")
                    .Set(ArtistThemes.Color("#00000066"), "ToggleButtonBackgroundChecked")
                    .Set(ArtistThemes.Color("#0000007A"), "ToggleButtonBackgroundCheckedPointerOver")
                    .Set(ArtistThemes.Color("#0000008C"), "ToggleButtonBackgroundCheckedPressed")
                    .Set(ArtistThemes.Color("#FFFFFF40"), "ToggleButtonBorderBrushPointerOver", "ToggleButtonBorderBrushPressed")
                    .Set(ArtistThemes.Color("#FFFFFF9C"), "ToggleButtonBorderBrushChecked", "ToggleButtonBorderBrushCheckedPointerOver", "ToggleButtonBorderBrushCheckedPressed");
            }
            ArtistFocus(downloaded);
            ArtistFocus(input);
        }
        else if (album)
        {
            count.Foreground = albumMuted;
            if (input is Grid { Children.Count: > 0 } wrapper && wrapper.Children[0] is TextBox searchBox)
            {
                StyleTintedSearchBox(searchBox);
                if (wrapper.Children.Count > 1 && wrapper.Children[1] is FrameworkElement searchIcon)
                    Ui.Tint(searchIcon, albumMuted);
                AlbumFocus(searchBox);
            }
            if (!Ui.IsClay)
            {
                downloadedStates!
                    .Follow(frameSurfaceHover, "ToggleButtonBackgroundPointerOver", "ToggleButtonBackgroundChecked")
                    .Follow(frameSurfacePressed, "ToggleButtonBackgroundPressed", "ToggleButtonBackgroundCheckedPointerOver", "ToggleButtonBackgroundCheckedPressed")
                    .Follow(frameSurfaceHover, "ToggleButtonBorderBrushPointerOver")
                    .Follow(frameSurfacePressed, "ToggleButtonBorderBrushPressed")
                    .Set(ArtistThemes.Color("#1ED760"), "ToggleButtonBorderBrushChecked")
                    .Set(ArtistThemes.Color("#4AE37F"), "ToggleButtonBorderBrushCheckedPointerOver")
                    .Set(ArtistThemes.Color("#19BD54"), "ToggleButtonBorderBrushCheckedPressed");
            }
            AlbumFocus(downloaded);
        }
        else if (!Ui.IsClay)
        {
            var normalBorder = ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Overlay, 0x1A));
            var checkedBorder = ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Accent, 0x66));
            downloadedStates!
                .Set(ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Overlay, 0x14)), "ToggleButtonBackgroundPointerOver")
                .Set(ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Overlay, 0x1C)), "ToggleButtonBackgroundPressed")
                .Set(ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Accent, 0x14)), "ToggleButtonBackgroundChecked")
                .Set(ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Accent, 0x20)), "ToggleButtonBackgroundCheckedPointerOver")
                .Set(ArtistThemes.Color(ThemePalette.WithAlpha(Ui.P.Accent, 0x2A)), "ToggleButtonBackgroundCheckedPressed")
                .Set(normalBorder, "ToggleButtonBorderBrushPointerOver", "ToggleButtonBorderBrushPressed")
                .Set(checkedBorder, "ToggleButtonBorderBrushChecked", "ToggleButtonBorderBrushCheckedPointerOver", "ToggleButtonBorderBrushCheckedPressed");
        }
        AutomationProperties.SetLiveSetting(count, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
        var filterChip = Ui.IsClay ? ClayVisuals.WrapCardWithShadow(downloaded, (float)ClayVisuals.PillRadius,
            tinted: artist || album, blurRadius: 12, offsetY: 5) : (FrameworkElement)downloaded;
        filterChip.HorizontalAlignment = HorizontalAlignment.Left;
        filterChip.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(filterChip, 1);
        Grid.SetColumn(count, 2);
        toolbar.Children.Add(filterChip);
        toolbar.Children.Add(count);
        void LayoutToolbar(double width)
        {
            if (width <= 0) return;
            bool narrow = width < 720;
            Grid.SetColumnSpan(input, narrow ? 3 : 1);
            Grid.SetRow(filterChip, narrow ? 1 : 0);
            Grid.SetColumn(filterChip, narrow ? 0 : 1);
            Grid.SetRow(count, narrow ? 1 : 0);
            if (narrow)
            {
                input.HorizontalAlignment = HorizontalAlignment.Stretch;
                input.MaxWidth = double.PositiveInfinity;
                input.Width = double.NaN;
                return;
            }
            if (filterChip.DesiredSize.Width <= 0) filterChip.Measure(new(double.PositiveInfinity, double.PositiveInfinity));
            if (count.Visibility == Visibility.Visible) count.Measure(new(double.PositiveInfinity, double.PositiveInfinity));
            double filterWidth = filterChip.DesiredSize.Width;
            double countWidth = count.Visibility == Visibility.Visible ? count.DesiredSize.Width : 0;
            input.HorizontalAlignment = HorizontalAlignment.Left;
            input.MaxWidth = 400;
            input.Width = Math.Min(400, Math.Max(150, width - filterWidth - countWidth - 24));
        }
        refresh = () => {
            bool active = model.Filters.Downloaded;
            downloaded.IsChecked = active;
            if (Ui.IsMinimal)
            {
                downloaded.BorderBrush = artist || album ? (active ? frameText : topbarControlBorder)
                    : Ui.Brush(active ? Ui.P.ChipSelected : Ui.P.GlassBorder);
                label.FontWeight = active ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
            }
            else if (Ui.IsClay)
            {
                ClayVisuals.StyleButton(downloaded, artist || album, selected: active);
                var ink = downloaded.Foreground;
                label.Foreground = ink;
                label.FontWeight = active ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
                Ui.Tint(icon, ink);
                if (downloaded.Content is StackPanel oldRow) oldRow.Children.Clear();
                var row = Ui.Row(icon, label);
                if (active)
                {
                    var check = Ui.Icon("check", 13);
                    Ui.Tint(check, ink);
                    row.Children.Insert(0, check);
                }
                downloaded.Content = null;
                downloaded.Content = row;
                filterChip.Measure(new(double.PositiveInfinity, double.PositiveInfinity));
            }
            else
            {
                // Album pages keep the fixed Openfy green on their tint (album-pages spec); only plain pages follow the theme.
                var color = album ? (active ? Ui.Brush("#1ED760") : albumMuted) : Ui.Brush(artist ? ArtistSecondaryText : active ? Ui.P.Accent : Ui.P.TextMuted);
                label.Foreground = color; Ui.Tint(icon, color);
                downloaded.Background = album ? albumTrackSurface : Ui.Brush(artist ? (active ? "#00000066" : "#00000026") : (active ? ThemePalette.WithAlpha(Ui.P.Accent, 0x14) : ThemePalette.WithAlpha(Ui.P.Overlay, 0x0B)));
                downloaded.BorderBrush = album ? active ? Ui.Brush("#1ED760") : albumTrackSurface : Ui.Brush(artist ? (active ? "#FFFFFF9C" : "#FFFFFF40") : (active ? ThemePalette.WithAlpha(Ui.P.Accent, 0x66) : ThemePalette.WithAlpha(Ui.P.Overlay, 0x10)));
            }
            count.Text = (model.Filters.Query.Trim().Length > 0 || active ? model.Songs.Count + " de " + model.UnfilteredSongs.Length : model.Songs.Count.ToString()) + " canciones";
            if (album) count.Visibility = model.Filters.Query.Trim().Length > 0 || active ? Visibility.Visible : Visibility.Collapsed;
            LayoutToolbar(toolbar.ActualWidth);
        };
        RoutedEventHandler toggle = (_, _) => {
            applyingCatalogFilter = true;
            try { model.UpdateFilters(filter => filter.Downloaded = downloaded.IsChecked == true); }
            finally { applyingCatalogFilter = false; }
            refreshCatalogFilter?.Invoke();
        };
        downloaded.Click += toggle; Ui.OnRelease(downloaded, () => downloaded.Click -= toggle);
        SizeChangedEventHandler resize = (_, args) => LayoutToolbar(args.NewSize.Width);
        toolbar.SizeChanged += resize; Ui.OnRelease(toolbar, () => toolbar.SizeChanged -= resize);
        if (Ui.IsClay && (artist || album)) RegisterClayTintRepaint(downloaded, refresh);
        refresh(); return toolbar;
    }

    private FrameworkElement CollectionEmptyState()
    {
        if (model.Filters.Downloaded) {
            var empty = new StackPanel();
            empty.Children.Add(CatalogEmptyState("download", "No hay canciones descargadas que coincidan.", "Desactiva Solo descargadas para ver el resto de la colección."));
            empty.Children.Add(Ui.Button("Mostrar todas las canciones", () => { applyingCatalogFilter = true; try { model.UpdateFilters(filter => filter.Downloaded = false); } finally { applyingCatalogFilter = false; } refreshCatalogFilter?.Invoke(); }));
            return empty;
        }
        bool query = model.LibraryFilter.Trim().Length > 0;
        return CatalogEmptyState(model.Page == "favorites" ? "heart" : "music", query ? "Ninguna canción coincide." : model.Page == "favorites" ? "Aquí van las que más te gustan." : "Esta colección está esperando su primera canción.", query ? "Prueba con otro título, artista o álbum." : model.Page == "favorites" ? "Toca el corazón de cualquier canción para guardarla aquí." : "Abre las opciones de una canción y añádela a esta playlist.");
    }

    private void BuildSavedCollection()
    {
        if (model.Page == "localalbum") { BuildAlbumPage(local: true); return; }
        bool artist = model.Page == "localartist";
        var hero = new Grid { ColumnSpacing = 24, RowSpacing = 16, Margin = new(0, 4, 0, 8) };
        if (artist) artistHeroStage = hero;
        hero.ColumnDefinitions.Add(new() { Width = GridLength.Auto }); hero.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        hero.RowDefinitions.Add(new() { Height = GridLength.Auto }); hero.RowDefinitions.Add(new() { Height = GridLength.Auto });
        var artwork = CatalogArtworkView(model.CatalogArtwork, 160, artist, model.Page == "favorites"); hero.Children.Add(artwork); Grid.SetRowSpan(artwork, 2);
        var copy = new StackPanel { Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        var kind = Ui.Muted(model.CatalogKind, 12);
        if (!Ui.IsClay) copy.Children.Add(kind);
        var title = Ui.Heading(model.Heading, 40); title.Tag = "display"; title.CharacterSpacing = -30; copy.Children.Add(title);
        string time = CatalogDuration(model.UnfilteredSongs.Sum(song => song.Duration));
        string trackCount = Ui.IsClay ? I18n.Tp("counts.song", model.UnfilteredSongs.Length) : model.UnfilteredSongs.Length + " canciones";
        var detail = Ui.Muted((model.CatalogSubtitle.Length > 0 ? model.CatalogSubtitle + " · " : "") + trackCount + (time.Length > 0 ? " · " + time : ""), 12);
        if (artist) { kind.Foreground = detail.Foreground = Ui.Brush(ArtistSecondaryText); title.Foreground = Ui.Brush(ThemePalette.Classic.Text); }
        copy.Children.Add(detail);
        Grid.SetColumn(copy, 1); hero.Children.Add(copy);
        var actions = new CollectionWrapPanel(12, 8);
        actions.Children.Add(CollectionPlaybackControls(out var refreshPlayback));
        if (model.Page == "favorites") {
            var download = Ui.AsyncButton("Descargar favoritas", model, model.DownloadFavoritesAsync);
            SetCollectionButtonContent(download, "download", "Descargar favoritas");
            download.IsEnabled = model.UnfilteredSongs.Length > 0;
            actions.Children.Add(WrapActionButton(download, artist));
        }
        if (model.CurrentOfflineKey != null)
            actions.Children.Add(WrapActionButton(Ui.AsyncButton(model.CollectionDownloadLabel, model, model.ToggleCollectionDownloadAsync), artist));
        if (model.CurrentPlaylist is { } playlist) {
            actions.Children.Add(WrapActionButton(Ui.Button("Editar nombre", () => _ = model.RunAsync(async () => { var name = await AskAsync("Editar playlist", playlist.Name); if (name != null) await model.EditPlaylistAsync(playlist, name); })), artist));
            actions.Children.Add(WrapActionButton(Ui.Button("Compartir playlist", () => OpenFriends(playlist.Id)), artist));
        }
        Grid.SetColumn(actions, 1); Grid.SetRow(actions, 1); hero.Children.Add(actions);
        SizeChangedEventHandler resize = (_, args) => {
            bool narrow = args.NewSize.Width < 650; double size = args.NewSize.Width < 420 ? 88 : narrow ? 112 : 160;
            artwork.Width = artwork.Height = size; hero.ColumnSpacing = narrow ? 16 : 24; title.FontSize = args.NewSize.Width < 420 ? 28 : narrow ? 32 : 40;
            Grid.SetRowSpan(artwork, narrow ? 1 : 2); Grid.SetColumn(actions, narrow ? 0 : 1); Grid.SetColumnSpan(actions, narrow ? 2 : 1);
        };
        hero.SizeChanged += resize; Ui.OnRelease(hero, () => hero.SizeChanged -= resize); catalog.Children.Add(hero);
        catalog.Children.Add(CollectionToolbar(out var refreshToolbar));
        var empty = new StackPanel(); catalog.Children.Add(empty);
        refreshCatalogFilter = () => {
            refreshPlayback(); refreshToolbar(); ClearCatalogPanel(empty);
            trackSection.Visibility = model.Songs.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
            empty.Visibility = model.Songs.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            if (model.Songs.Count == 0) empty.Children.Add(CollectionEmptyState());
        };
        refreshCatalogFilter();
    }
}
