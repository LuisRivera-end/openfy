using System.Runtime.InteropServices.WindowsRuntime;
using System.Text.Json;
using Microsoft.UI.Xaml.Media.Imaging;
using Openfy.Core;
using Windows.Graphics.Imaging;
using Windows.Storage;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    /// <summary>
    /// --recap-check &lt;dir&gt;: opens the isolated library's recap inside the ephemeral WebView2 host,
    /// captures the Home card in new/seen states with RenderTargetBitmap and each story slide with
    /// CoreWebView2.CapturePreviewAsync, verifies seen persistence, and writes recap-check.json.
    /// </summary>
    public async Task RecapCheckAsync(string directory)
    {
        directory = Path.GetFullPath(directory);
        Directory.CreateDirectory(directory);

        await model.RefreshRecapAsync();
        var period = model.HomeRecapPeriod
            ?? model.RecapPeriods.FirstOrDefault(p => p.Kind == "year")
            ?? model.RecapPeriods.FirstOrDefault()
            ?? throw new InvalidOperationException("No hay ningún resumen disponible en la biblioteca aislada.");

        var summary = (period.Id == model.HomeRecapPeriod?.Id ? model.HomeRecapSummary : null)
            ?? await model.LoadRecapSummaryAsync(period.Id)
            ?? throw new InvalidOperationException($"No se pudo cargar el resumen {period.Id}.");

        // Warm artwork URLs so home mosaic and virtual host artwork requests render immediately.
        var warmTasks = new List<Task>();
        foreach (string url in RecapRules.CollectCoverUrls(summary, 6))
            warmTasks.Add(SafeGetArtworkAsync(url, 512));
        foreach (var track in summary.Top.Tracks.Take(5))
            if (!string.IsNullOrWhiteSpace(track.Artwork)) warmTasks.Add(SafeGetArtworkAsync(track.Artwork, 256));
        foreach (var artist in summary.Top.Artists.Take(5))
            if (!string.IsNullOrWhiteSpace(artist.Artwork)) warmTasks.Add(SafeGetArtworkAsync(artist.Artwork, 1024));
        foreach (var album in summary.Top.Albums.Take(5))
            if (!string.IsNullOrWhiteSpace(album.Artwork)) warmTasks.Add(SafeGetArtworkAsync(album.Artwork, 512));
        if (warmTasks.Count > 0)
            await Task.WhenAny(Task.WhenAll(warmTasks), Task.Delay(5000));

        async Task SafeGetArtworkAsync(string url, int size)
        {
            try { await model.Artwork.GetAsync(url, size); } catch { }
        }

        // Ensure Home builds and decodes mosaic thumbnails before capturing.
        await model.NavigateLocalAsync("home");
        BuildCatalog();
        await Task.Delay(700);

        async Task<(int Width, int Height)> SaveRootPngAsync(string fileName)
        {
            root.UpdateLayout();
            var bitmap = new RenderTargetBitmap();
            await bitmap.RenderAsync(root);
            var pixels = (await bitmap.GetPixelsAsync()).ToArray();
            if (bitmap.PixelWidth <= 0 || bitmap.PixelHeight <= 0)
                throw new InvalidOperationException($"La captura {fileName} no produjo píxeles.");

            var folder = await StorageFolder.GetFolderFromPathAsync(directory);
            var file = await folder.CreateFileAsync(fileName, CreationCollisionOption.ReplaceExisting);
            using var stream = await file.OpenAsync(FileAccessMode.ReadWrite);
            var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId, stream);
            encoder.SetPixelData(
                BitmapPixelFormat.Bgra8,
                BitmapAlphaMode.Premultiplied,
                (uint)bitmap.PixelWidth,
                (uint)bitmap.PixelHeight,
                96,
                96,
                pixels);
            await encoder.FlushAsync();
            return (bitmap.PixelWidth, bitmap.PixelHeight);
        }

        string homeNewFile = "00-home-new.png";
        var (homeNewW, homeNewH) = await SaveRootPngAsync(homeNewFile);

        // Exercise animated entrances with RichMotion enabled before initializing the WebView2 host.
        bool prevEffects = model.Settings.Effects;
        bool prevMotionUi = model.Settings.MotionUi;
        if (!prevEffects) model.Settings.Effects = true;
        if (!prevMotionUi) model.Settings.MotionUi = true;
        bool richMotionActive = MotionUi.RichMotion;

        await OpenRecapOverlayAsync(summary, checkMode: true);
        var session = recapSession ?? throw new InvalidOperationException("No se pudo abrir la superposición de historias.");
        bool hostReady = await session.WaitUntilReadyAsync();
        if (!hostReady)
            throw new InvalidOperationException("El reproductor WebView2 de Tu resumen no respondió con 'ready'.");

        var expectedSlides = RecapRules.BuildStorySlides(summary);
        var slideReports = new List<object>();
        var failures = new List<string>();
        if (!richMotionActive)
            failures.Add("MotionUi.RichMotion no está activo durante --recap-check.");

        for (int i = 0; i < expectedSlides.Count; i++)
        {
            var slide = expectedSlides[i];
            if (slide.Id is "topArtist" or "topAlbum")
            {
                await session.SeekSlideForCheckAsync(i, settled: false, animateEntrance: true);
                await Task.Delay(380);
                await session.CapturePreviewPngAsync(Path.Combine(directory, $"{i + 1:00}-{slide.Id}-start.png"));
            }

            await session.SeekSlideForCheckAsync(i, settled: true);
            await Task.Delay(slide.Id is "topTrack" or "topTracks" or "topArtist" or "topAlbum" ? 550 : 250);
            string fileName = $"{i + 1:00}-{slide.Id}.png";
            var (w, h) = await session.CapturePreviewPngAsync(Path.Combine(directory, fileName));

            await session.SeekSlideForCheckAsync(i, settled: false, animateEntrance: true);
            await Task.Delay(slide.Id is "topArtist" or "topAlbum" ? 1650 : 620);
            double sceneOpacity = await session.ProbeActiveSceneOpacityAsync();
            string animatedFileName = $"{i + 1:00}-{slide.Id}-animated.png";
            var (aw, ah) = await session.CapturePreviewPngAsync(Path.Combine(directory, animatedFileName));

            bool slideOpacityOk = sceneOpacity >= 0.99;
            if (!slideOpacityOk)
                failures.Add($"{slide.Id}: opacity={sceneOpacity:F3}");

            slideReports.Add(new
            {
                index = i,
                id = slide.Id,
                tone = slide.Tone,
                dwellMs = slide.DwellMs,
                trackKey = slide.TrackKey,
                file = fileName,
                width = w,
                height = h,
                animatedFile = animatedFileName,
                animatedWidth = aw,
                animatedHeight = ah,
                effectiveOpacity = sceneOpacity,
                animatedOpacityPassed = slideOpacityOk,
            });
        }

        if (!prevEffects) model.Settings.Effects = false;
        if (!prevMotionUi) model.Settings.MotionUi = false;

        await model.MarkRecapSeenAsync(summary.PeriodId);
        CloseRecapOverlay();
        BuildCatalog();
        await Task.Delay(600);

        string homeSeenFile = "99-home-seen.png";
        var (homeSeenW, homeSeenH) = await SaveRootPngAsync(homeSeenFile);

        var seenState = await model.Store.ReadAsync<RecapSeenState>("recap-seen");
        bool seenPersisted = seenState?.SeenPeriodIds?.Contains(summary.PeriodId) == true;
        if (!seenPersisted)
            failures.Add("No se persistió el estado visto en recap-seen.json.");

        bool passed = richMotionActive && seenPersisted && failures.Count == 0;
        var report = new
        {
            passed,
            engine = "webview2",
            richMotionActive,
            periodId = summary.PeriodId,
            slideCount = expectedSlides.Count,
            failures,
            slides = slideReports,
            homeNew = new { file = homeNewFile, width = homeNewW, height = homeNewH },
            homeSeen = new { file = homeSeenFile, width = homeSeenW, height = homeSeenH },
            seenPersisted,
        };

        await File.WriteAllTextAsync(
            Path.Combine(directory, "recap-check.json"),
            JsonSerializer.Serialize(report, Contracts.Json));
    }
}
