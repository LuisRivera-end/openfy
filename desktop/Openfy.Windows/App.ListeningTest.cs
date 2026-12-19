using System.Text.Json;
using System.Diagnostics;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;

namespace Openfy.Windows;

public partial class App
{
    // --benchmark-mode tray --fixture <local track>. Use an isolated copy of the library.
    private async Task BenchmarkTrayAsync()
    {
        var samples = new List<object>();
        try
        {
            var args = Environment.GetCommandLineArgs();
            bool tickOnShow = args.Contains("--tray-tick");
            int fixture = Array.IndexOf(args, "--fixture");
            if (fixture < 0 || !args.Contains("--data-dir") || !args.Contains("--state-dir"))
                throw new IOException("La prueba requiere un archivo local, datos y estado aislados.");
            await model!.Host.CallAsync<JsonElement>("importPaths", new { paths = new[] { Path.GetFullPath(args[fixture + 1]) } });
            for (int i = 0; i < 100; i++) { await model.RefreshAsync(); if (model.Library.Tracks.Count > 0) break; await Task.Delay(100); }
            var track = model.Library.Tracks.First();
            var song = model.Describe(new("local", track.Id));
            await model.PlayAsync(song, model.Queue.Prepend(song));
            model.ShowLocal("favorites");
            await Task.Delay(600);
            model.ShowLocal("home");
            await Task.Delay(2000);
            using var process = Process.GetCurrentProcess();
            var page = main!.Content;
            for (int cycle = 0; cycle < 3; cycle++) {
                double start = model.Engine.Position;
                main.AppWindow.Hide();
                UpdatePlaybackWindows();
                await Task.Delay(11000);
                process.Refresh();
                long resident = process.WorkingSet64, committed = process.PrivateMemorySize64;
                long managed = GC.GetTotalMemory(false), heap = GC.GetGCMemoryInfo().TotalCommittedBytes;
                double played = model.Engine.Position - start;
                if (!model.Playing || played < 10 || model.MainWindowVisible || trimAfter != long.MaxValue)
                    throw new IOException("La reproducción o la limpieza en bandeja falló.");
                var frame = new TaskCompletionSource<double>(TaskCreationOptions.RunContinuationsAsynchronously);
                var watch = new Stopwatch();
                double visibleMs = -1, contentMs = -1;
                var pause = GC.GetTotalPauseDuration();
                var cpu = process.TotalProcessorTime;
                void Rendered(object? sender, object e) => frame.TrySetResult(watch.Elapsed.TotalMilliseconds);
                void ContentChanged() { if (contentMs < 0) contentMs = watch.Elapsed.TotalMilliseconds; }
                void Changed(object? sender, System.ComponentModel.PropertyChangedEventArgs args)
                {
                    if (model.MainWindowVisible && visibleMs < 0) visibleMs = watch.Elapsed.TotalMilliseconds;
                }
                CompositionTarget.Rendering += Rendered;
                model.ContentChanged += ContentChanged;
                model.PropertyChanged += Changed;
                var at = DateTimeOffset.Now;
                watch.Start();
                try {
                    var restore = ShowMainAsync(activate: false);
                    double showMs = watch.Elapsed.TotalMilliseconds;
                    ((Microsoft.UI.Xaml.FrameworkElement)page).UpdateLayout();
                    double layoutMs = watch.Elapsed.TotalMilliseconds;
                    // Exercise a periodic tick arriving just as WinUI makes the window visible.
                    if (tickOnShow) { UpdatePlaybackWindows(); model.Tick(); }
                    double tickMs = watch.Elapsed.TotalMilliseconds - layoutMs;
                    double renderingMs = await frame.Task.WaitAsync(TimeSpan.FromSeconds(3));
                    double frameMs = watch.Elapsed.TotalMilliseconds;
                    if (visibleMs >= 0 && visibleMs < renderingMs || contentMs >= 0 && contentMs < renderingMs)
                        throw new IOException("La ventana actualizó el contenido antes del primer dibujo.");
                    samples.Add(new { cycle, at, resident, committed, managed, heap, played, showMs, layoutMs, tickOnShow, tickMs,
                        renderingMs, frameMs, visibleMs, contentMs, pauseMs = (GC.GetTotalPauseDuration() - pause).TotalMilliseconds,
                        cpuMs = (process.TotalProcessorTime - cpu).TotalMilliseconds });
                    await restore;
                    if (!model.MainWindowVisible || restorePaint != null)
                        throw new IOException("La restauración no sincronizó el reproductor.");
                } finally {
                    CompositionTarget.Rendering -= Rendered;
                    model.ContentChanged -= ContentChanged;
                    model.PropertyChanged -= Changed;
                }
                await Task.Delay(1000);
                if (!model.MainWindowVisible || !ReferenceEquals(page, main.Content) || !model.Playing)
                    throw new IOException("No se recuperó la vista con reproducción activa.");
            }
            var artwork = Path.Combine(args[Array.IndexOf(args, "--data-dir") + 1], "artwork");
            var cover = Directory.EnumerateFiles(artwork, "*.webp").First();
            await main.CheckShelfArtworkAsync("/api/artwork/" + Path.GetFileName(cover));
            await model.Store.WriteAsync("tray-performance", new { passed = true, queue = model.Queue.Count, samples });
        } catch (Exception error) {
            await model!.Store.WriteAsync("tray-performance", new { passed = false, error = error.ToString(), samples });
        }
    }

    // Explicit QA mode. Call with isolated --data-dir and --state-dir.
    private async Task ListeningSmokeAsync(string fixture)
    {
        var steps = new Dictionary<string, object>();
        try
        {
            void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
            await model!.Host.CallAsync<JsonElement>("importPaths", new { paths = new[] { Path.GetFullPath(fixture) } });
            for (int i = 0; i < 100; i++) { await model.RefreshAsync(); if (model.Library.Tracks.Count > 0) break; await Task.Delay(100); }
            var track = model.Library.Tracks.First(); var song = model.Describe(new("local", track.Id)); model.Volume = 0;
            await model.RefreshListeningAsync();
            var initialStats = model.Statistics;
            await model.PlayAsync(song); main!.AppWindow.Hide();
            UpdatePlaybackWindows();
            model.LyricsVisible = true;
            Require(!model.MainWindowVisible && !model.WantsLyrics, "La ventana oculta mantuvo activas las letras.");
            await Task.Delay(TimeSpan.FromSeconds(track.Duration + 1)); model.Tick();
            await model.Listening.CheckpointAsync(); await model.Listening.FlushAsync();
            Require(ReferenceEquals(model.Statistics, initialStats), "Se recalcularon estadísticas en la bandeja.");
            if (track.Duration >= 14) {
                Require(trimAfter == long.MaxValue, "No se liberaron las vistas inactivas.");
                var point = await model.Store.ReadAsync<JsonElement>("playback-position");
                Require(point.ValueKind == JsonValueKind.Object && point.GetProperty("position").GetDouble() > 0,
                    "No se guardó la posición durante la reproducción en bandeja.");
                steps["checkpointBytes"] = new FileInfo(Path.Combine(model.Store.Root, "playback-position.json")).Length;
            }
            var statistics = await model.Api.GetAsync<ListeningStats>("api/telemetry/stats?period=all"); var stats = statistics.ByTrack.GetValueOrDefault(track.Id) ?? throw new InvalidOperationException("No se guardó la escucha nativa.");
            Require(stats.Plays == 1, "La escucha completa en bandeja no produjo exactamente una reproducción.");
            Require(stats.ListenedMs >= track.Duration * 900, "No se guardaron los minutos reales de escucha."); steps["backgroundPlayback"] = stats;
            model.LyricsVisible = false;
            await ShowMainAsync(activate: false);
            for (int i = 0; i < 100 && model.Statistics.ByTrack.GetValueOrDefault(track.Id)?.Plays != 1; i++) await Task.Delay(100);
            Require(model.MainWindowVisible && model.Statistics.ByTrack.GetValueOrDefault(track.Id)?.Plays == 1,
                "La ventana restaurada no recuperó la escucha pendiente.");
            steps["restoredStatistics"] = true;
            await model.PlayAsync(song); await Task.Delay(250); await model.SeekAsync(track.Duration - .2); await Task.Delay(600); model.Tick();
            await model.Listening.CheckpointAsync(); await model.Listening.FlushAsync();
            statistics = await model.Api.GetAsync<ListeningStats>("api/telemetry/stats?period=all"); Require(statistics.ByTrack[track.Id].Plays == 1, "Saltar al final sumó una reproducción."); steps["seekExcluded"] = true;
            await model.Listening.FlushAsync();
            Require((await model.Api.GetAsync<ListeningStats>("api/telemetry/stats?period=all")).ByTrack[track.Id].Plays == 1, "Reintentar la sincronización duplicó la reproducción."); steps["idempotentSync"] = true;
            model.ShowLocal("library"); model.UpdateFilters(filter => filter.Genre = "Sin género"); Require(model.Songs.Count == 1, "El filtro por género no conservó la canción sin etiquetas.");
            model.UpdateFilters(filter => filter.Source = "youtube"); Require(model.Songs.Count == 0, "El filtro de origen mezcló canciones locales."); model.ResetFilters(); Require(model.Songs.Count == 1, "Limpiar filtros no restauró la biblioteca."); steps["filters"] = true;
            await model.ShowMostPlayedAsync(); Require(model.Songs.Count == 1 && model.Songs[0].Plays == 1, "El ranking nativo no reflejó la escucha."); steps["ranking"] = true;
            await File.WriteAllTextAsync(Path.Combine(model.Store.Root, "listening-smoke.json"), JsonSerializer.Serialize(new { passed = true, steps }, Contracts.Json));
        }
        catch (Exception error) { await File.WriteAllTextAsync(Path.Combine(model!.Store.Root, "listening-smoke.json"), JsonSerializer.Serialize(new { passed = false, error = error.ToString(), steps }, Contracts.Json)); }
        finally { await ShutdownAsync(); }
    }
}
