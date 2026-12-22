using System.Diagnostics;
using System.Text.Json;
using Openfy.Core;
using Openfy.Windows.ViewModels;

namespace Openfy.Windows;

public partial class App
{
    // Live QA uses the normal swap chain and an isolated desktop profile, unlike screenshot checks.
    internal static readonly bool VideoBenchmark = Environment.GetCommandLineArgs().Contains("--video-benchmark")
        && Environment.GetCommandLineArgs().Contains("--state-dir") && Environment.GetCommandLineArgs().Contains("--data-dir");

    private sealed record VideoCase(string VideoId, string Title, string Artist, int HoverMs, int SampleMs = 5000);

    private async Task MeasureVideosAsync()
    {
        var state = MainViewModel.StateDirectory();
        var path = Path.Combine(state, "video-benchmark.jsonl");
        var vm = model!;
        vm.Volume = 0;
        try
        {
            var cases = JsonSerializer.Deserialize<VideoCase[]>(await File.ReadAllTextAsync(Path.Combine(state, "cases.json")), Contracts.Json)!;
            foreach (var item in cases)
            {
                if (item.VideoId.Length != 11 || item.VideoId.Any(c => !char.IsAsciiLetterOrDigit(c) && c != '-' && c != '_'))
                    throw new InvalidDataException("Invalid video ID");
                var clip = new YouTubeVideo(item.VideoId, item.Title, [item.Artist], null, null, null, VideoType: "OMV");
                vm.Engine.Pause();
                if (item.HoverMs >= Views.Ui.VideoIntentMs)
                {
                    await Task.Delay(Views.Ui.VideoIntentMs);
                    _ = vm.PrepareVideoAsync(item.VideoId);
                    await Task.Delay(item.HoverMs - Views.Ui.VideoIntentMs);
                }
                var samples = new List<int[]>();
                long? audio = null, frame = null, video = null, both = null;
                var clock = Stopwatch.StartNew();
                using var cancel = new CancellationTokenSource();
                var audioProbe = Task.Run(async () =>
                {
                    while (!cancel.IsCancellationRequested)
                    {
                        if (vm.Engine.Playing && vm.Engine.AudiblePosition > .001) return clock.ElapsedMilliseconds;
                        await Task.Delay(5);
                    }
                    return -1L;
                });
                var play = vm.PlayVideosAsync([clip], 0);
                int height = 0, retries = 0;
                while (clock.ElapsedMilliseconds < (both ?? 20000) + item.SampleMs)
                {
                    if (play.IsFaulted) await play;
                    if (audioProbe.IsCompletedSuccessfully) audio ??= audioProbe.Result;
                    var surface = fullscreen?.BenchmarkSurface;
                    if (surface?.VideoId == item.VideoId && surface.Position is double pos)
                    {
                        var ms = clock.ElapsedMilliseconds;
                        if (surface.Ready) { frame ??= ms; height = (int)surface.FrameHeight; }
                        if (pos > .001) video ??= ms;
                        retries = surface.RetryCount;
                        if (audio.HasValue && video.HasValue && frame.HasValue)
                        {
                            both ??= ms;
                            samples.Add([(int)(ms - both.Value), (int)Math.Round(vm.Engine.AudiblePosition * 1000),
                                (int)Math.Round(pos * 1000), surface.Ready ? 1 : 0, vm.Engine.Buffering ? 1 : 0]);
                        }
                    }
                    if (vm.VideoFailed || !string.IsNullOrEmpty(vm.Error)) break;
                    await Task.Delay(8);
                }
                cancel.Cancel();
                await audioProbe;
                await File.AppendAllTextAsync(path, JsonSerializer.Serialize(new { item.VideoId, item.Title, item.HoverMs,
                    audio, frame, video, both, height, retries, samples, failed = vm.VideoFailed || !string.IsNullOrEmpty(vm.Error) }, Contracts.Json) + "\n");
                if (!both.HasValue) break;
                await play;
            }
        }
        catch (Exception error)
        {
            await File.AppendAllTextAsync(path, JsonSerializer.Serialize(new { failure = error.GetType().Name, error.HResult }) + "\n");
            SessionLog.Write("video.benchmark", "failed", error: error);
        }
    }
}
