using Openfy.Core;
using Openfy.Windows.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private static IEnumerable<T> DescendantsOf<T>(DependencyObject root) where T : DependencyObject
    {
        var stack = new Stack<DependencyObject>();
        stack.Push(root);
        while (stack.Count > 0)
        {
            var current = stack.Pop();
            if (current is T match) yield return match;
            for (int i = VisualTreeHelper.GetChildrenCount(current) - 1; i >= 0; i--)
                stack.Push(VisualTreeHelper.GetChild(current, i));
        }
    }

    private async Task<object> CheckIntegratedSearchAsync(SectionFixtureServer fixture)
    {
        async Task Until(Func<bool> ready) { for (int i = 0; i < 60 && !ready(); i++) await Task.Delay(50); if (!ready()) throw new IOException($"La búsqueda no completó la carga esperada: categoría={searchCategory}, canciones={model.Songs.Count}, scroll={ActiveSearchScroll()?.VerticalOffset}/{ActiveSearchScroll()?.ScrollableHeight}, viewport={ActiveSearchScroll()?.ViewportHeight}, carga={model.SearchState(searchCategory).Loading}, más={model.SearchHasMore(searchCategory)}."); }
        if (!searchTabs.Keys.ToHashSet().SetEquals(["all", "song", "artist", "album", "video"]))
            throw new IOException("Las categorías de búsqueda no coinciden con las cinco secciones disponibles.");
        if (navButtons.ContainsKey("search") || searchSurface.Visibility != Visibility.Visible || pageScroll.Visibility != Visibility.Collapsed)
            throw new IOException("La búsqueda conserva navegación duplicada o scroll anidado.");
        if (model.Songs.Count != 20 || fixture.SearchContinuations != 0) throw new IOException("Todo carga continuaciones en segundo plano.");
        if (!searchSongRows.IsItemClickEnabled) throw new IOException("La lista de canciones de búsqueda no permite clic en toda la fila.");
        var firstSong = model.Songs[0].Entry.Song!;
        model.SetCheckDownloaded(firstSong, true);
        root.UpdateLayout();
        var summaryDownloaded = DescendantsOf<ContentControl>(searchOverview)
            .Where(ctrl => AutomationProperties.GetName(ctrl) == "Descargada en este PC")
            .ToArray();
        if (summaryDownloaded.Length < 4 || summaryDownloaded.Count(ctrl => ctrl.Visibility == Visibility.Visible) != 1)
            throw new IOException($"El resumen de búsqueda no muestra el indicador de descarga esperado: visibles={summaryDownloaded.Count(ctrl => ctrl.Visibility == Visibility.Visible)}/{summaryDownloaded.Length}.");
        await CaptureSectionAsync("search-summary");
        double available = searchSurface.ActualHeight;
        await model.RunAsync(() => Task.FromException(new IOException("Aviso de reproducción de prueba"))); root.UpdateLayout();
        if (!shellNotices.Children.OfType<AlertBar>().Any(bar => bar.Text == I18n.Explain("action", AlertReason.Unknown)) || searchSurface.ActualHeight >= available) throw new IOException("La búsqueda oculta los avisos generales.");
        await model.RunAsync(() => Task.CompletedTask); root.UpdateLayout();
        SelectSearchCategory("song"); await Task.Delay(250); root.UpdateLayout();
        var firstRowContainer = searchSongRows.ContainerFromIndex(0) as FrameworkElement
            ?? throw new IOException("No se materializó la primera fila de canciones en búsqueda.");
        var secondRowContainer = searchSongRows.ContainerFromIndex(1) as FrameworkElement
            ?? throw new IOException("No se materializó la segunda fila de canciones en búsqueda.");
        bool firstHasDownload = DescendantsOf<ContentControl>(firstRowContainer)
            .Any(ctrl => AutomationProperties.GetName(ctrl) == "Descargada en este PC" && ctrl.Visibility == Visibility.Visible);
        bool secondHasDownload = DescendantsOf<ContentControl>(secondRowContainer)
            .Any(ctrl => AutomationProperties.GetName(ctrl) == "Descargada en este PC" && ctrl.Visibility == Visibility.Visible);
        if (!firstHasDownload || secondHasDownload)
            throw new IOException($"El indicador de descarga en Canciones no coincide con la biblioteca: primera={firstHasDownload}, segunda={secondHasDownload}.");
        bool hasDarkPlayScrim = DescendantsOf<Border>(firstRowContainer)
            .Any(border => border.Background is SolidColorBrush { Color: { A: >= 0x99, R: 0, G: 0, B: 0 } }
                && border.Opacity == 1
                && border.Child is Grid { Children.Count: 2 });
        if (!hasDarkPlayScrim)
            throw new IOException("El botón de reproducción sobre la portada de búsqueda carece de scrim oscuro opaco o conservó Opacity=0 en XAML.");
        await CaptureSectionAsync("search-songs-initial");
        model.SetCheckDownloaded(firstSong, false);
        root.UpdateLayout();
        bool clearedDownload = DescendantsOf<ContentControl>(firstRowContainer)
            .All(ctrl => AutomationProperties.GetName(ctrl) != "Descargada en este PC" || ctrl.Visibility == Visibility.Collapsed);
        if (!clearedDownload)
            throw new IOException("El indicador de descarga en búsqueda no se ocultó al quitar la descarga.");
        var source = searchSongRows.ItemsSource;
        ActiveSearchScroll()?.ChangeView(null, ActiveSearchScroll()!.ScrollableHeight, null, true);
        await Until(() => model.Songs.Count == 30 && !model.SearchSongsLoading); root.UpdateLayout();
        if (!ReferenceEquals(source, searchSongRows.ItemsSource)) throw new IOException("La continuación sustituye la lista de canciones.");
        int realized = Enumerable.Range(0, model.Songs.Count).Count(i => searchSongRows.ContainerFromIndex(i) != null);
        if (realized == 0 || Ui.Find<ItemsStackPanel>(searchSongRows) == null || searchSongRows.ActualHeight >= model.Songs.Count * 60) throw new IOException("La búsqueda no mantiene un viewport acotado y un panel virtualizado.");
        await CaptureSectionAsync("search-songs");
        ActiveSearchScroll()?.ChangeView(null, 200, null, true); await Task.Delay(100);
        double offset = ActiveSearchScroll()?.VerticalOffset ?? 0; int before = fixture.SearchRequests;
        await model.ArtistAsync("fixture-artist");
        root.UpdateLayout();
        bool artistHasDarkScrim = DescendantsOf<Border>(catalog)
            .Any(border => border.Background is SolidColorBrush { Color: { A: >= 0x99, R: 0, G: 0, B: 0 } }
                && border.Opacity == 1
                && border.Child is Grid { Children.Count: 2 });
        if (!artistHasDarkScrim)
            throw new IOException("La página de artista no mantiene el scrim oscuro opaco con Opacity=1 en XAML.");
        string artistSongTitle = model.Songs[0].Title;
        bool artistFavSyncedOff = DescendantsOf<Button>(catalog)
            .Any(btn => AutomationProperties.GetName(btn) == "Añadir a favoritos: " + artistSongTitle);
        model.SetCheckDownloaded(firstSong, true);
        root.UpdateLayout();
        bool artistFavSyncedOn = DescendantsOf<Button>(catalog)
            .Any(btn => AutomationProperties.GetName(btn) == "Quitar de favoritos: " + artistSongTitle);
        model.SetCheckDownloaded(firstSong, false);
        root.UpdateLayout();
        if (!artistFavSyncedOff || !artistFavSyncedOn)
            throw new IOException($"El corazón de favorito en la página de artista no se sincronizó al actualizar la biblioteca: antes={artistFavSyncedOff}, después={artistFavSyncedOn}.");
        double savedOffset = searchOffsets["song"];
        var restoreClock = System.Diagnostics.Stopwatch.StartNew();
        ReturnToSearch();
        await Until(() => !restoringSearchOffset && ActiveSearchScroll() is { } scroll && Math.Abs(scroll.VerticalOffset - offset) <= 2);
        double restoreMs = restoreClock.Elapsed.TotalMilliseconds;
        await YieldForCatalogPaintAsync();
        if (model.Page != "search" || searchCategory != "song" || model.Songs.Count != 30 || Math.Abs((ActiveSearchScroll()?.VerticalOffset ?? 0) - offset) > 2 || fixture.SearchRequests != before)
            throw new IOException($"Volver del artista pierde la categoría, resultados o posición: página={model.Page}, categoría={searchCategory}, canciones={model.Songs.Count}, posición={ActiveSearchScroll()?.VerticalOffset}/{offset}, solicitudes={fixture.SearchRequests - before}.");
        SelectSearchCategory("artist"); await Task.Delay(150); ActiveSearchScroll()?.ChangeView(null, ActiveSearchScroll()!.ScrollableHeight, null, true);
        await Until(() => model.Artists.Count == 12 && !model.SearchArtistsLoading);
        SelectSearchCategory("album"); await Task.Delay(150); ActiveSearchScroll()?.ChangeView(null, ActiveSearchScroll()!.ScrollableHeight, null, true);
        await Until(() => model.Albums.Count == 12 && !model.SearchAlbumsLoading);
        await CaptureSectionAsync("search-albums");
        var sample = model.Songs[0].Entry.Song!;
        for (int i = 0; i < 200; i++) model.Songs.Add(model.Describe(new("youtube", Song: sample with { VideoId = $"stress{i:00000}", Title = "Canción de prueba " + i })));
        SelectSearchCategory("song"); await Task.Delay(200); root.UpdateLayout();
        int stressRealized = Enumerable.Range(0, model.Songs.Count).Count(i => searchSongRows.ContainerFromIndex(i) != null);
        if (stressRealized <= 0 || stressRealized >= 150) throw new IOException($"La lista materializa demasiadas filas: {stressRealized}/{model.Songs.Count}.");
        model.Query = ""; model.EmptySearch(); root.UpdateLayout();
        if (searchCategory != "all" || model.Songs.Count != 0 || model.Artists.Count != 0 || model.Albums.Count != 0 || !DownloadText(searchOverview).Contains("¿Qué quieres escuchar?"))
            throw new IOException("Limpiar no recupera la búsqueda vacía.");
        return new { passed = true, songContinuations = 1, artistContinuations = 1, albumContinuations = 1, realized, stressSongs = 230, stressRealized, savedOffset, restoredOffset = offset, restoreMs, downloadIndicator = true, darkPlayScrim = true, empty = true };
    }
}

