using System.Diagnostics;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Imaging;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    // Exercise the actual shelf viewport with a local cover so the check does not depend on the network.
    internal async Task CheckShelfArtworkAsync(string url)
    {
        var cards = Enumerable.Range(0, 10).Select(_ => CatalogArtworkView(url, 180, shelf: true)).ToArray();
        var shelf = (StackPanel)HomeShelf("Prueba de portadas", cards);
        shelf.Width = 520;
        var scroll = (ScrollViewer)shelf.Children.Last();
        catalog.Children.Insert(0, shelf);
        try {
            pageScroll.ChangeView(null, 0, null, true);
            root.UpdateLayout();
            var first = Ui.Find<Image>(cards[0])!;
            var last = Ui.Find<Image>(cards[^1])!;
            static async Task WaitForCover(Image image) {
                for (int i = 0; i < 60; i++) {
                    if (image.Source is BitmapImage { PixelWidth: > 0 }) return;
                    await Task.Delay(50);
                }
                throw new IOException("Falta una portada visible de Inicio.");
            }
            await WaitForCover(first);
            if (last.Source != null) throw new IOException("Se cargó una portada lejana antes de desplazar la fila.");
            scroll.ChangeView(scroll.ScrollableWidth, null, null, true);
            await WaitForCover(last);
        } finally {
            catalog.Children.Remove(shelf);
            Ui.ReleaseTree(shelf, permanent: true);
        }
    }

    internal async Task<object> CheckNavigationPerformanceAsync()
    {
        model.SeedNavigationCheck(500);
        model.ShowLocal("home"); root.UpdateLayout(); await Task.Delay(100);
        var homeElements = catalog.Children.ToArray();
        UIElement[]? favoriteElements = null;
        var changes = 0;
        System.Collections.Specialized.NotifyCollectionChangedEventHandler changed = (_, _) => changes++;
        var observedSongs = model.Songs; observedSongs.CollectionChanged += changed;
        System.ComponentModel.PropertyChangedEventHandler sourceChanged = (_, args) => { if (args.PropertyName == nameof(model.Songs)) { observedSongs.CollectionChanged -= changed; observedSongs = model.Songs; observedSongs.CollectionChanged += changed; } };
        model.PropertyChanged += sourceChanged;
        var samples = new List<object>();
        try {
            for (int cycle = 0; cycle < 4; cycle++) {
                foreach (var page in new[] { "favorites", "home" }) {
                    changes = 0;
                    var clock = Stopwatch.StartNew(); model.ShowLocal(page);
                    double modelMs = clock.Elapsed.TotalMilliseconds;
                    root.UpdateLayout(); double layoutMs = clock.Elapsed.TotalMilliseconds;
                    await Task.Delay(100);
                    if (page == "home" && !homeElements.SequenceEqual(catalog.Children)) throw new IOException("Inicio se reconstruye al volver sin cambios.");
                    if (page == "favorites") {
                        if (favoriteElements != null && !favoriteElements.SequenceEqual(catalog.Children)) throw new IOException("Favoritas se reconstruye al volver sin cambios.");
                        favoriteElements ??= catalog.Children.ToArray();
                    }
                    int realized = Enumerable.Range(0, tracks.Items.Count).Count(i => tracks.ContainerFromIndex(i) != null);
                    samples.Add(new { cycle, page, modelMs, layoutMs, changes, realized });
                    if (cycle > 0 && changes != 0) throw new IOException("Navegar sin cambios vuelve a modificar la lista de canciones.");
                    if (page == "favorites" && (model.Songs.Count != 500 || realized is <= 0 or >= 100)) throw new IOException($"Favoritas no virtualiza la colección: {realized} contenedores.");
                }
            }
        } finally { observedSongs.CollectionChanged -= changed; model.PropertyChanged -= sourceChanged; }
        model.SeedNavigationCheck(501); model.ShowLocal("home"); root.UpdateLayout();
        bool refreshedHome = DownloadText(catalog).Contains("501 canciones");
        model.ShowLocal("favorites"); root.UpdateLayout();
        bool refreshedFavorites = model.Songs.Count == 501 && DownloadText(catalog).Any(text => text.StartsWith("501 canciones"));
        if (!refreshedHome || !refreshedFavorites) throw new IOException("La vista reutilizada no incorpora los cambios de biblioteca.");
        await Task.Delay(100); root.UpdateLayout();
        var field = Ui.Find<CollectionSearchBox>(catalog) ?? throw new IOException("Falta el buscador de Favoritas.");
        field.Focus(FocusState.Programmatic);
        field.Text = "499"; await Task.Delay(100); root.UpdateLayout();
        bool searchPreserved = ReferenceEquals(field, Ui.Find<CollectionSearchBox>(catalog)) && model.Songs.Count == 1;
        var searchDetail = $"texto={field.Text}, consulta={model.LibraryFilter}, resultados={model.Songs.Count}, mismoCampo={ReferenceEquals(field, Ui.Find<CollectionSearchBox>(catalog))}";
        model.ShowLocal("home"); model.ShowLocal("favorites"); root.UpdateLayout();
        bool filterPreserved = model.Songs.Count == 1 && Ui.Find<CollectionSearchBox>(catalog)?.Text == "499";
        model.ResetFilters(); root.UpdateLayout();
        if (!searchPreserved || !filterPreserved || model.Songs.Count != 501) throw new IOException($"La navegación pierde la búsqueda o sus filtros: búsqueda={searchPreserved}, filtro={filterPreserved}, canciones={model.Songs.Count}; {searchDetail}.");
        ReleaseIdleViews();
        if (trackTables.Count != 1 || cachedHome != null || libraryViews.Count != 0 || tracks.Items.Count != 501)
            throw new IOException("La limpieza en bandeja no conservó solo la tabla activa.");
        model.ShowLocal("home"); root.UpdateLayout();
        model.ShowLocal("favorites"); root.UpdateLayout();
        if (tracks.Items.Count != 501 || Ui.Find<CollectionSearchBox>(catalog) == null)
            throw new IOException("No se recuperó Favoritas después de liberar las vistas.");
        return new { passed = true, songs = 500, refreshedHome, refreshedFavorites, searchPreserved, filterPreserved, idleViewsReleased = true, samples };
    }
}
