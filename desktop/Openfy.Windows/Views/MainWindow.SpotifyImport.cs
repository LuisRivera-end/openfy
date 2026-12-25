using System.Net.Http;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Openfy.Core;
using Openfy.Windows.Services;
using Windows.Storage.Pickers;

namespace Openfy.Windows.Views;

/// <summary>
/// Spotify import (Settings › Library › Import from Spotify), same flow as app/components/SpotifyImportView.vue:
/// pick the export, preview, start, poll every 2 s while running or paused, resume a failed job,
/// review uncertain matches, list the missing ones and cancel with confirmation.
/// </summary>
public sealed partial class MainWindow
{
    private SpotifyImportJob? spotifyJob;
    private SpotifyReviewItem[] spotifyReview = [];
    private string spotifyReviewJobId = "";
    private string spotifyError = "";
    private bool spotifyBusy;
    private bool spotifyResolving;
    private bool spotifyConfirmingCancel;
    private bool spotifyPolling;
    private StackPanel? spotifyHost;
    private DispatcherQueueTimer? spotifyTimer;

    private void BuildSpotifyImportSettings()
    {
        var intro = Ui.Muted(I18n.T("spotifyImport.intro"), 13);
        intro.LineHeight = 20;
        intro.Margin = new(0, 0, 0, 14);
        catalog.Children.Add(intro);
        var section = SettingsSection();
        var host = new StackPanel { Spacing = 0 };
        section.Children.Add(host);
        spotifyHost = host;
        spotifyConfirmingCancel = false;
        Ui.OnRelease(host, () =>
        {
            if (spotifyHost == host) spotifyHost = null;
            StopSpotifyPolling();
        });
        RenderSpotifyImport();
        _ = SpotifyTickAsync(clearError: true);
    }

    private async Task SpotifyTickAsync(bool clearError = false)
    {
        if (spotifyPolling) return;
        spotifyPolling = true;
        try
        {
            await SpotifyRefreshAsync();
            if (clearError) spotifyError = "";
        }
        catch { spotifyError = I18n.T("spotifyImport.errors.connection"); }
        finally { spotifyPolling = false; RenderSpotifyImport(); }
    }

    private async Task SpotifyRefreshAsync()
    {
        var next = await model.Api.SpotifyImportJobAsync();
        spotifyJob = next;
        if (next?.Phase == SpotifyImport.Complete)
        {
            if (spotifyReviewJobId != next.Id)
            {
                var items = await model.Api.SpotifyReviewAsync(next.Id);
                // The user may have cancelled or uploaded another file while the list was loading.
                if (spotifyJob?.Id == next.Id) { spotifyReview = items; spotifyReviewJobId = next.Id; }
            }
        }
        else { spotifyReview = []; spotifyReviewJobId = ""; }
    }

    private void SyncSpotifyPolling()
    {
        bool shouldPoll = spotifyHost != null && spotifyJob?.Active == true;
        if (shouldPoll && spotifyTimer == null)
        {
            spotifyTimer = DispatcherQueue.CreateTimer();
            spotifyTimer.Interval = SpotifyImport.PollInterval;
            spotifyTimer.Tick += SpotifyTimerTick;
            spotifyTimer.Start();
        }
        else if (!shouldPoll) StopSpotifyPolling();
    }

    private void SpotifyTimerTick(DispatcherQueueTimer sender, object args) => _ = SpotifyTickAsync();

    private void StopSpotifyPolling()
    {
        if (spotifyTimer == null) return;
        spotifyTimer.Stop();
        spotifyTimer.Tick -= SpotifyTimerTick;
        spotifyTimer = null;
    }

    private static string SpotifyFailure(Exception failure, string fallbackKey) =>
        failure is HttpRequestException http && SpotifyImport.HasServerMessage(http.StatusCode) && !string.IsNullOrWhiteSpace(http.Message)
            ? http.Message : I18n.T(fallbackKey);

    private async Task SpotifyActionAsync(string fallbackKey, Func<Task> action)
    {
        if (spotifyBusy) return;
        spotifyError = "";
        spotifyBusy = true;
        RenderSpotifyImport();
        try { await action(); }
        catch (Exception failure) { SessionLog.Write("spotify.import", "failed", error: failure); spotifyError = SpotifyFailure(failure, fallbackKey); }
        finally { spotifyBusy = false; RenderSpotifyImport(); }
    }

    private async Task PickSpotifyExportAsync()
    {
        var picker = new FileOpenPicker();
        picker.FileTypeFilter.Add(".zip");
        picker.FileTypeFilter.Add(".json");
        WinRT.Interop.InitializeWithWindow.Initialize(picker, WindowsIntegration.Handle(this));
        var file = await picker.PickSingleFileAsync();
        if (file == null) return;
        await SpotifyActionAsync("spotifyImport.errors.upload", async () =>
        {
            var info = new FileInfo(file.Path);
            if (info.Length > SpotifyImport.ArchiveBytes) { spotifyError = I18n.T("spotifyImport.errors.tooLarge"); return; }
            await using var stream = new FileStream(file.Path, FileMode.Open, FileAccess.Read, FileShare.Read, 81920, useAsync: true);
            spotifyJob = await model.Api.UploadSpotifyExportAsync(stream, info.Length);
            spotifyReview = []; spotifyReviewJobId = "";
        });
    }

    private Task StartSpotifyImportAsync() => SpotifyActionAsync("spotifyImport.errors.start", async () =>
    {
        if (spotifyJob is not { } job) return;
        spotifyJob = await model.Api.StartSpotifyImportAsync(job.Id);
    });

    private Task CancelSpotifyImportAsync()
    {
        spotifyConfirmingCancel = false;
        return SpotifyActionAsync("spotifyImport.errors.cancel", async () =>
        {
            if (spotifyJob is not { } job) return;
            await model.Api.CancelSpotifyImportAsync(job.Id);
            spotifyJob = null; spotifyReview = []; spotifyReviewJobId = "";
        });
    }

    private async Task ResolveSpotifyAsync(int index, string? videoId)
    {
        if (spotifyResolving || spotifyJob is not { } job) return;
        spotifyError = "";
        spotifyResolving = true;
        RenderSpotifyImport();
        try
        {
            await model.Api.ResolveSpotifyReviewAsync(job.Id, index, videoId);
            spotifyReview = spotifyReview.Where(item => item.Index != index).ToArray();
            await SpotifyRefreshAsync();
        }
        catch (Exception failure) { SessionLog.Write("spotify.import", "failed", error: failure); spotifyError = SpotifyFailure(failure, "spotifyImport.errors.review"); }
        finally { spotifyResolving = false; RenderSpotifyImport(); }
    }

    private void RenderSpotifyImport()
    {
        var host = spotifyHost;
        SyncSpotifyPolling();
        if (host == null) return;
        foreach (var child in host.Children.OfType<DependencyObject>().ToArray()) Ui.ReleaseTree(child);
        host.Children.Clear();
        var job = spotifyJob?.Phase == SpotifyImport.Cancelled ? null : spotifyJob;

        if (!string.IsNullOrEmpty(spotifyError)) host.Children.Add(SpotifyNotice(spotifyError, error: true));

        if (job == null)
        {
            var choose = Ui.Button(spotifyBusy ? I18n.T("spotifyImport.uploading") : I18n.T("spotifyImport.chooseFile"), () => _ = PickSpotifyExportAsync());
            choose.IsEnabled = !spotifyBusy;
            host.Children.Add(SettingRow(I18n.T("spotifyImport.chooseTitle"), I18n.T("spotifyImport.chooseDesc"), choose));
        }
        else if (job.Phase == SpotifyImport.Preview)
        {
            host.Children.Add(SpotifyStats(
                ("spotifyImport.preview.tracks", job.Totals.Tracks),
                ("spotifyImport.preview.saved", job.Totals.Saved),
                ("spotifyImport.preview.playlists", job.Totals.Playlists)));
            var start = Ui.PrimaryButton(I18n.T("spotifyImport.preview.start"), () => _ = StartSpotifyImportAsync());
            start.IsEnabled = !spotifyBusy;
            host.Children.Add(SpotifyActions(SpotifyCancelButton(!spotifyBusy), start));
        }
        else if (job.Active)
        {
            if (job.Phase == SpotifyImport.Paused) host.Children.Add(SpotifyNotice(I18n.T("spotifyImport.paused"), error: false));
            var bar = new ProgressBar { Minimum = 0, Maximum = 100, Value = job.ProcessedPercent, Margin = new(0, 18, 0, 10) };
            AutomationProperties.SetName(bar, I18n.T("spotifyImport.progress.title"));
            host.Children.Add(bar);
            var processed = Ui.Muted(I18n.T("spotifyImport.progress.processed", ("processed", job.Progress.Processed), ("total", job.Totals.Tracks)), 13);
            AutomationProperties.SetLiveSetting(processed, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
            host.Children.Add(processed);
            host.Children.Add(SpotifyStats(
                ("spotifyImport.progress.matched", job.Progress.Matched),
                ("spotifyImport.progress.review", job.Progress.Review),
                ("spotifyImport.progress.missing", job.Progress.Missing)));
            host.Children.Add(SpotifyActions(SpotifyCancelButton(true)));
        }
        else if (job.Phase == SpotifyImport.Failed)
        {
            host.Children.Add(SpotifyNotice(string.IsNullOrWhiteSpace(job.Error) ? I18n.T("spotifyImport.errors.connection") : job.Error, error: true));
            host.Children.Add(SpotifyStats(
                ("spotifyImport.progress.matched", job.Progress.Matched),
                ("spotifyImport.progress.review", job.Progress.Review),
                ("spotifyImport.progress.missing", job.Progress.Missing)));
            var resume = Ui.PrimaryButton(I18n.T("spotifyImport.failed.resume"), () => _ = StartSpotifyImportAsync());
            resume.IsEnabled = !spotifyBusy;
            host.Children.Add(SpotifyActions(SpotifyCancelButton(true), resume));
        }
        else if (job.Phase == SpotifyImport.Complete)
        {
            host.Children.Add(SpotifySubtitle(I18n.T("spotifyImport.complete.title")));
            host.Children.Add(SpotifyStats(
                ("spotifyImport.progress.matched", job.Progress.Matched),
                ("spotifyImport.progress.omitted", job.Progress.Omitted),
                ("spotifyImport.progress.missing", job.Progress.Missing)));

            var pending = spotifyReview.Where(item => item.Status == "review").ToArray();
            var missing = spotifyReview.Where(item => item.Status == "missing").ToArray();
            host.Children.Add(SpotifySubtitle(I18n.T("spotifyImport.review.title")));
            if (pending.Length == 0) host.Children.Add(Ui.Muted(I18n.T("spotifyImport.review.empty"), 13));
            else
            {
                host.Children.Add(Ui.Text(I18n.Tp("spotifyImport.review.count", pending.Length), 13, true));
                host.Children.Add(Ui.Muted(I18n.T("spotifyImport.review.desc"), 13));
            }
            foreach (var item in pending) host.Children.Add(SpotifyReviewEntry(item));

            if (missing.Length > 0)
            {
                host.Children.Add(SpotifySubtitle(I18n.T("spotifyImport.missing.title")));
                host.Children.Add(Ui.Text(I18n.Tp("spotifyImport.missing.count", missing.Length), 13, true));
                host.Children.Add(Ui.Muted(I18n.T("spotifyImport.missing.desc"), 13));
                foreach (var item in missing) host.Children.Add(SpotifyEntry(SpotifyTrackLabel(item.Track)));
            }
            host.Children.Add(SpotifyActions(SpotifyCancelButton(true)));
        }

        if (spotifyConfirmingCancel && job != null)
        {
            var confirm = new StackPanel { Spacing = 8, Margin = new(0, 22, 0, 0), Padding = new(16), CornerRadius = new(12), Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0B)) };
            AutomationProperties.SetName(confirm, I18n.T("spotifyImport.cancel.confirm"));
            confirm.Children.Add(Ui.Text(I18n.T("spotifyImport.cancel.confirm"), 13, true));
            var desc = Ui.Muted(I18n.T("spotifyImport.cancel.desc"), 12); desc.TextWrapping = TextWrapping.Wrap;
            confirm.Children.Add(desc);
            var keep = Ui.Button(I18n.T("spotifyImport.cancel.keep"), () => { spotifyConfirmingCancel = false; RenderSpotifyImport(); });
            var discard = Ui.Button(I18n.T("spotifyImport.cancel.button"), () => _ = CancelSpotifyImportAsync());
            discard.Foreground = Ui.Brush(Ui.P.Danger);
            discard.IsEnabled = !spotifyBusy;
            confirm.Children.Add(SpotifyActions(keep, discard));
            host.Children.Add(confirm);
        }
    }

    private Button SpotifyCancelButton(bool enabled)
    {
        var button = Ui.Button(I18n.T("spotifyImport.cancel.button"), () => { spotifyConfirmingCancel = true; RenderSpotifyImport(); });
        button.IsEnabled = enabled;
        return button;
    }

    private static FrameworkElement SpotifyActions(params Button[] buttons)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, Margin = new(0, 18, 0, 8) };
        foreach (var button in buttons) row.Children.Add(Ui.IsClay ? ClayVisuals.WrapControl(button) : button);
        return row;
    }

    private static TextBlock SpotifySubtitle(string text)
    {
        var block = Ui.Text(text, 15, true);
        block.Margin = new(0, 26, 0, 10);
        return block;
    }

    private static FrameworkElement SpotifyNotice(string text, bool error)
    {
        var block = Ui.Text(text, 13);
        block.TextWrapping = TextWrapping.Wrap;
        if (error) block.Foreground = Ui.Brush(Ui.P.Danger);
        AutomationProperties.SetLiveSetting(block, error ? Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Assertive : Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
        return new Border { Child = block, Padding = new(14, 10, 14, 10), Margin = new(0, 12, 0, 4), CornerRadius = new(12), Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0B)) };
    }

    private static FrameworkElement SpotifyStats(params (string Key, int Value)[] stats)
    {
        var grid = new Grid { ColumnSpacing = 12, Margin = new(0, 16, 0, 0) };
        for (int i = 0; i < stats.Length; i++)
        {
            grid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            var cell = new StackPanel { Spacing = 4 };
            cell.Children.Add(Ui.Muted(I18n.T(stats[i].Key), 12));
            cell.Children.Add(Ui.Text(stats[i].Value.ToString(System.Globalization.CultureInfo.CurrentCulture), 20, true));
            var card = new Border { Child = cell, Padding = new(14, 12, 14, 12), CornerRadius = new(12), Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0B)) };
            Grid.SetColumn(card, i);
            grid.Children.Add(card);
        }
        return grid;
    }

    private static (string Title, string Artists) SpotifyTrackLabel(SpotifyReviewTrack track) => (track.Title, string.Join(", ", track.Artists));

    private static StackPanel SpotifyEntry((string Title, string Artists) label)
    {
        var entry = new StackPanel { Spacing = 10, Padding = new(0, 14, 0, 14), BorderBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D)), BorderThickness = new(0, 0, 0, 1) };
        var track = new StackPanel { Spacing = 4 };
        track.Children.Add(Ui.Text(label.Title, 13, true));
        track.Children.Add(Ui.Muted(label.Artists, 12));
        entry.Children.Add(track);
        return entry;
    }

    private FrameworkElement SpotifyReviewEntry(SpotifyReviewItem item)
    {
        var entry = SpotifyEntry(SpotifyTrackLabel(item.Track));
        var candidates = new StackPanel { Spacing = 8 };
        AutomationProperties.SetName(candidates, I18n.T("spotifyImport.review.candidates", ("title", item.Track.Title)));
        foreach (var candidate in item.Candidates.Take(SpotifyImport.MaxCandidates))
        {
            string artists = string.Join(", ", candidate.Artists);
            string detail = candidate.Duration is { } seconds ? $"{artists} · {SpotifyClock(seconds)}" : artists;
            var copy = new StackPanel { Spacing = 3 };
            copy.Children.Add(Ui.Text(candidate.Title, 13, true));
            copy.Children.Add(Ui.Muted(detail, 12));
            string videoId = candidate.VideoId;
            var button = Ui.Button(candidate.Title, () => _ = ResolveSpotifyAsync(item.Index, videoId),
                I18n.T("spotifyImport.review.choose", ("title", candidate.Title), ("artists", artists)));
            button.Content = copy;
            button.CornerRadius = new(12);
            button.HorizontalAlignment = HorizontalAlignment.Stretch;
            button.HorizontalContentAlignment = HorizontalAlignment.Left;
            button.Padding = new(14, 10, 14, 10);
            button.IsEnabled = !spotifyResolving;
            candidates.Children.Add(button);
        }
        entry.Children.Add(candidates);
        var omit = Ui.Button(I18n.T("spotifyImport.review.omit"), () => _ = ResolveSpotifyAsync(item.Index, null),
            I18n.T("spotifyImport.review.omitAria", ("title", item.Track.Title)));
        omit.HorizontalAlignment = HorizontalAlignment.Left;
        omit.IsEnabled = !spotifyResolving;
        entry.Children.Add(Ui.IsClay ? ClayVisuals.WrapControl(omit) : omit);
        return entry;
    }

    private static string SpotifyClock(double seconds)
    {
        var time = TimeSpan.FromSeconds(Math.Max(0, Math.Floor(seconds)));
        return time.TotalHours >= 1 ? $"{(int)time.TotalHours}:{time.Minutes:00}:{time.Seconds:00}" : $"{(int)time.TotalMinutes}:{time.Seconds:00}";
    }
}
