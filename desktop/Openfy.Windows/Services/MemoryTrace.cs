using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml.Media.Imaging;
using Openfy.Core;
using Openfy.Windows.ViewModels;
using Openfy.Windows.Views;

namespace Openfy.Windows.Services;

/// <summary>
/// Opt-in memory diagnostics (<c>OPENFY_MEMORY_TRACE=1</c>) writing <c>memory.sample</c> entries
/// to the native session log (<c>native.jsonl</c>). Zero cost when disabled.
/// </summary>
internal static class MemoryTrace
{
    private const uint GrGdiObjects = 0;
    private const uint GrUserObjects = 1;
    private const double BytesPerMb = 1024.0 * 1024.0;

    internal static readonly bool Enabled =
        string.Equals(Environment.GetEnvironmentVariable("OPENFY_MEMORY_TRACE"), "1", StringComparison.Ordinal);

    private static readonly object TrackGate = new();
    private static readonly object WriteGate = new();
    private static readonly List<WeakReference<TrackArtwork>> TrackedArtworks = [];
    private static readonly List<WeakReference<BitmapImage>> TrackedVideoQueueBitmaps = [];

    private static MainViewModel? boundModel;
    private static DispatcherQueue? boundDispatcher;
    private static Func<PlayerWindow?>? fullscreenAccessor;
    private static DispatcherQueueTimer? periodicTimer;
    private static DispatcherQueueTimer? trackTimer;
    private static bool stopped;

    [DllImport("user32.dll")]
    private static extern uint GetGuiResources(IntPtr hProcess, uint uiFlags);

    internal static void Attach(MainViewModel model, DispatcherQueue dispatcher, Func<PlayerWindow?> getFullscreen)
    {
        if (!Enabled) return;
        try
        {
            Stop();
            stopped = false;
            boundModel = model;
            boundDispatcher = dispatcher;
            fullscreenAccessor = getFullscreen;

            model.PropertyChanged += OnModelPropertyChanged;

            trackTimer = dispatcher.CreateTimer();
            trackTimer.Interval = TimeSpan.FromSeconds(3);
            trackTimer.IsRepeating = false;
            trackTimer.Tick += OnTrackTimerTick;

            periodicTimer = dispatcher.CreateTimer();
            periodicTimer.Interval = TimeSpan.FromSeconds(30);
            periodicTimer.IsRepeating = true;
            periodicTimer.Tick += OnPeriodicTimerTick;
            periodicTimer.Start();
        }
        catch
        {
            // Diagnostics must never interfere with startup or playback.
        }
    }

    internal static void Stop()
    {
        if (!Enabled) return;
        stopped = true;
        try
        {
            if (boundModel != null)
            {
                boundModel.PropertyChanged -= OnModelPropertyChanged;
                boundModel = null;
            }
            if (trackTimer != null)
            {
                trackTimer.Stop();
                trackTimer.Tick -= OnTrackTimerTick;
                trackTimer = null;
            }
            if (periodicTimer != null)
            {
                periodicTimer.Stop();
                periodicTimer.Tick -= OnPeriodicTimerTick;
                periodicTimer = null;
            }
            boundDispatcher = null;
            fullscreenAccessor = null;
        }
        catch
        {
            // Ignore teardown errors.
        }
    }

    internal static void TrackArtwork(TrackArtwork artwork)
    {
        if (!Enabled) return;
        lock (TrackGate) TrackedArtworks.Add(new WeakReference<TrackArtwork>(artwork));
    }

    internal static void TrackVideoQueueBitmap(BitmapImage bitmap)
    {
        if (!Enabled) return;
        lock (TrackGate) TrackedVideoQueueBitmaps.Add(new WeakReference<BitmapImage>(bitmap));
    }

    internal static void RecordStage(bool active)
    {
        if (!Enabled || stopped) return;
        Sample("stage", stageOverride: active);
    }

    private static void OnModelPropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (stopped || e.PropertyName != nameof(MainViewModel.Current)) return;
        boundDispatcher?.TryEnqueue(() =>
        {
            if (stopped || trackTimer == null) return;
            trackTimer.Stop();
            trackTimer.Start();
        });
    }

    private static void OnTrackTimerTick(DispatcherQueueTimer sender, object args)
    {
        sender.Stop();
        if (stopped) return;
        Sample("track");
    }

    private static void OnPeriodicTimerTick(DispatcherQueueTimer sender, object args)
    {
        if (stopped) return;
        Sample("timer");
    }

    private static void Sample(string reason, bool? stageOverride = null)
    {
        if (!Enabled) return;
        try
        {
            string? directory = SessionLog.DirectoryPath;
            if (string.IsNullOrEmpty(directory)) return;

            using var process = Process.GetCurrentProcess();
            process.Refresh();

            double privateMB = ToMB(process.PrivateMemorySize64);
            double workingSetMB = ToMB(process.WorkingSet64);
            int handles = process.HandleCount;
            uint gdi = SafeGetGuiResources(process.Handle, GrGdiObjects);
            uint user = SafeGetGuiResources(process.Handle, GrUserObjects);
            int threads = process.Threads.Count;

            double managedMB = ToMB(GC.GetTotalMemory(false));
            GC.Collect();
            GC.WaitForPendingFinalizers();
            GC.Collect();
            double managedAfterGcMB = ToMB(GC.GetTotalMemory(true));

            process.Refresh();
            double privateAfterGcMB = ToMB(process.PrivateMemorySize64);

            int gen2Count = GC.CollectionCount(2);
            var gcInfo = GC.GetGCMemoryInfo();
            double gcFragmentedMB = ToMB(gcInfo.FragmentedBytes);
            double gcHeapSizeMB = ToMB(gcInfo.HeapSizeBytes);

            var model = boundModel;
            int videoMatches = model?.VideoMatches.Count ?? 0;
            int videoMisses = model?.VideoMissCount ?? 0;
            int failedVideoIds = model?.FailedVideoIds.Count ?? 0;

            var video = fullscreenAccessor?.Invoke()?.GetVideoMemorySnapshot() ?? default;
            bool videoStageActive = stageOverride ?? video.StageActive;

            int uiBitmapCache = Ui.BitmapCacheCount;
            int liveTrackArtwork = CountAndPrune(TrackedArtworks);
            int liveVideoQueueBitmaps = CountAndPrune(TrackedVideoQueueBitmaps);
            int mediaSourcesCreated = MusicVideoSurface.MediaSourcesCreated;
            int mediaSourcesDisposed = MusicVideoSurface.MediaSourcesDisposed;

            var entry = new
            {
                at = DateTimeOffset.UtcNow,
                session = SessionLog.SessionId,
                operation = "memory.sample",
                outcome = "recorded",
                reason,
                videoStageActive,
                privateMB,
                workingSetMB,
                handles,
                gdi,
                user,
                threads,
                managedMB,
                managedAfterGcMB,
                privateAfterGcMB,
                gen2Count,
                gcFragmentedMB,
                gcHeapSizeMB,
                videoQueueCards = video.QueueCards,
                videoQueueGridChildren = video.QueueGridChildren,
                videoQueueRealizedTarget = video.QueueRealizedTarget,
                videoMatches,
                videoMisses,
                failedVideoIds,
                uiBitmapCache,
                liveTrackArtwork,
                liveVideoQueueBitmaps,
                videoFrameWidth = video.FrameWidth,
                videoFrameHeight = video.FrameHeight,
                videoSourceAttached = video.SourceAttached,
                mediaSourcesCreated,
                mediaSourcesDisposed
            };

            string line = JsonSerializer.Serialize(entry, Contracts.Json) + Environment.NewLine;
            AppendLine(Path.Combine(directory, "native.jsonl"), line);
        }
        catch
        {
            // Best-effort diagnostics must never throw into UI or playback.
        }
    }

    private static void AppendLine(string path, string line)
    {
        lock (WriteGate)
        {
            byte[] bytes = Encoding.UTF8.GetBytes(line);
            for (int attempt = 0; attempt < 3; attempt++)
            {
                try
                {
                    using var stream = new FileStream(path, FileMode.Append, FileAccess.Write, FileShare.ReadWrite);
                    stream.Write(bytes, 0, bytes.Length);
                    return;
                }
                catch (IOException) when (attempt < 2)
                {
                    Thread.Sleep(5);
                }
            }
        }
    }

    private static uint SafeGetGuiResources(IntPtr handle, uint flags)
    {
        try { return GetGuiResources(handle, flags); }
        catch { return 0; }
    }

    private static int CountAndPrune<T>(List<WeakReference<T>> list) where T : class
    {
        lock (TrackGate)
        {
            int write = 0;
            for (int read = 0; read < list.Count; read++)
            {
                if (list[read].TryGetTarget(out _))
                {
                    list[write++] = list[read];
                }
            }
            if (write < list.Count)
                list.RemoveRange(write, list.Count - write);
            return write;
        }
    }

    private static double ToMB(long bytes) => Math.Round(bytes / BytesPerMb, 2);
}
