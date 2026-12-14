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
    /// --recap-check &lt;dir&gt;: opens the isolated library's recap, captures every story slide plus
    /// the Home card in new/seen states, verifies seen persistence, and writes recap-check.json.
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

        // Warm artwork URLs so home mosaic and story captures render with decoded covers.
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

        await OpenRecapOverlayAsync(summary, checkMode: true);
        var session = recapSession ?? throw new InvalidOperationException("No se pudo abrir la superposición de historias.");

        // Exercise the animated entrance path with RichMotion enabled as well.
        bool prevEffects = model.Settings.Effects;
        bool prevMotionUi = model.Settings.MotionUi;
        if (!prevEffects) model.Settings.Effects = true;
        if (!prevMotionUi) model.Settings.MotionUi = true;
        bool richMotionActive = MotionUi.RichMotion;

        var expectedSlides = RecapRules.BuildStorySlides(summary);
        var slideReports = new List<object>();
        var opacityFailures = new List<string>();
        if (!richMotionActive)
            opacityFailures.Add("MotionUi.RichMotion no está activo durante --recap-check.");

        for (int i = 0; i < expectedSlides.Count; i++)
        {
            var slide = expectedSlides[i];
            if (slide.Id is "topArtist" or "topAlbum")
            {
                session.SelectSlideForCheck(i, settled: false);
                await session.WaitPendingArtworkAsync(2000);
                await Task.Delay(180);
                await SaveRootPngAsync($"{i + 1:00}-{slide.Id}-start.png");
            }

            session.SelectSlideForCheck(i, settled: true);
            await session.WaitPendingArtworkAsync(4000);
            await Task.Delay(slide.Id is "topTrack" or "topTracks" or "topArtist" or "topAlbum" ? 550 : 250);
            string fileName = $"{i + 1:00}-{slide.Id}.png";
            var (w, h) = await SaveRootPngAsync(fileName);

            session.SelectSlideForCheck(i, settled: false, animateEntrance: true);
            await session.WaitPendingArtworkAsync(4000);
            await Task.Delay(slide.Id is "topArtist" or "topAlbum" ? 1650 : 620);
            var opacityCheck = session.GetBodyOpacityForCheck();
            string animatedFileName = $"{i + 1:00}-{slide.Id}-animated.png";
            var (aw, ah) = await SaveRootPngAsync(animatedFileName);

            bool slideOpacityOk = opacityCheck.EffectiveOpacity >= 0.99
                && (opacityCheck.SpotlightFrameEffectiveOpacity is not double sf || sf >= 0.99)
                && (opacityCheck.SpotlightCopyEffectiveOpacity is not double sc || sc >= 0.99)
                && (opacityCheck.AmbientEffectiveOpacity is not double sa || sa >= 0.99);
            if (!slideOpacityOk)
            {
                opacityFailures.Add(
                    $"{slide.Id}: body={opacityCheck.EffectiveOpacity:F3} (el={opacityCheck.ElementOpacity:F3}, vis={opacityCheck.VisualOpacity:F3})"
                    + (opacityCheck.SpotlightFrameEffectiveOpacity is double f ? $", frame={f:F3}" : "")
                    + (opacityCheck.SpotlightCopyEffectiveOpacity is double c ? $", copy={c:F3}" : "")
                    + (opacityCheck.AmbientEffectiveOpacity is double a ? $", ambient={a:F3}" : ""));
            }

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
                elementOpacity = opacityCheck.ElementOpacity,
                visualOpacity = opacityCheck.VisualOpacity,
                effectiveOpacity = opacityCheck.EffectiveOpacity,
                spotlightFrameEffectiveOpacity = opacityCheck.SpotlightFrameEffectiveOpacity,
                spotlightCopyEffectiveOpacity = opacityCheck.SpotlightCopyEffectiveOpacity,
                ambientEffectiveOpacity = opacityCheck.AmbientEffectiveOpacity,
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
            opacityFailures.Add("No se persistió el estado visto en recap-seen.json.");

        bool passed = richMotionActive && seenPersisted && opacityFailures.Count == 0;
        var report = new
        {
            passed,
            richMotionActive,
            periodId = summary.PeriodId,
            slideCount = expectedSlides.Count,
            failures = opacityFailures,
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
