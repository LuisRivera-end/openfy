using System.Runtime.InteropServices;
using NAudio.Wave;
using Openfy.Core;
using Openfy.Windows.Services;

namespace Openfy.Windows.Audio;

/// <summary>
/// Standalone audio preview engine for «Tu resumen» stories.
/// Uses its own WASAPI output and decoder pipeline, never touches the main player decks,
/// never reports listening telemetry, pauses the main player only while playing a preview,
/// and resumes it on close only if it remained paused by this engine.
/// </summary>
public sealed class RecapAudioPlayer : IAsyncDisposable
{
    public const int FadeInMs = 600;
    public const int FadeOutMs = 400;
    public const int ResumeFadeMs = 200;
    public const int SnippetMs = 20_000;
    public const double SnippetOffsetRatio = 0.35;

    private readonly BackendClient api;
    private readonly BackendHost host;
    private readonly AtomicStore store;
    private readonly AudioEngine mainEngine;
    private readonly Func<Library> getLibrary;
    private readonly Action<Action> ui;
    private readonly SemaphoreSlim gate = new(1, 1);

    private WasapiPlayer? output;
    private GainWaveProvider? gainProvider;
    private PreviewSession? activeSession;
    private CancellationTokenSource? snippetCts;

    private bool initialized;
    private bool disposed;
    private bool muted;
    private bool holdPaused;
    private bool pausedMainPlayer;
    private bool snippetStarted;
    private string? currentTrackKey;
    private int playToken;
    private int lastRequestedDurationMs;
    private double ratio = SnippetOffsetRatio, position;
    private long snippetStartedAtMs;
    private int snippetRemainingMs;

    public RecapAudioPlayer(
        BackendClient api,
        BackendHost host,
        AtomicStore store,
        AudioEngine mainEngine,
        Func<Library> getLibrary,
        Action<Action> ui)
    {
        this.api = api;
        this.host = host;
        this.store = store;
        this.mainEngine = mainEngine;
        this.getLibrary = getLibrary;
        this.ui = ui;
        this.mainEngine.Changed += OnMainEngineChanged;
    }

    public bool Muted => muted;
    public event Action? StateChanged;

    public async Task InitializeAsync(CancellationToken cancellation = default)
    {
        if (initialized) return;
        try
        {
            var saved = await store.ReadAsync<RecapAudioState>("recap-audio", cancellation);
            muted = saved?.Muted ?? false;
        }
        catch (Exception error) when (error is not OperationCanceledException)
        {
            muted = false;
        }
        initialized = true;
        ui(() => StateChanged?.Invoke());
    }

    public async Task PlayAsync(string? trackKey, int? durationMs = null, int? cue = null, int? positionMs = null)
    {
        if (disposed) return;
        await InitializeAsync();

        int requested = durationMs ?? 0;
        ratio = Math.Clamp(cue ?? 350, 0, 950) / 1000.0;
        position = Math.Clamp(positionMs ?? 0, 0, 12000) / 1000.0;
        if (cue == null && trackKey != null && trackKey == currentTrackKey && activeSession != null && !activeSession.Faulted)
        {
            if (durationMs.HasValue)
            {
                lastRequestedDurationMs = Math.Max(lastRequestedDurationMs, requested);
                if (holdPaused)
                {
                    snippetRemainingMs = Math.Max(snippetRemainingMs, requested);
                }
                else
                {
                    int elapsed = snippetStartedAtMs > 0 ? (int)Math.Max(0, Environment.TickCount64 - snippetStartedAtMs) : 0;
                    int rem = Math.Max(0, snippetRemainingMs - elapsed);
                    int needed = Math.Max(rem, requested);
                    if (needed > rem)
                        ScheduleSnippetStop(Volatile.Read(ref playToken), needed);
                }
            }
            return;
        }

        if (trackKey == null && currentTrackKey == null && activeSession == null) return;

        int token = Interlocked.Increment(ref playToken);
        currentTrackKey = trackKey;
        holdPaused = false;
        CancelSnippetTimer();
        lastRequestedDurationMs = requested;
        snippetRemainingMs = trackKey != null ? Math.Max(SnippetMs, requested) : 0;

        await FadeOutAndCloseSessionAsync(FadeOutMs, token);
        if (disposed || token != Volatile.Read(ref playToken)) return;
        if (trackKey == null || muted) return;

        await StartTrackAsync(trackKey, token);
    }

    public void Pause()
    {
        if (disposed || holdPaused || currentTrackKey == null) return;
        holdPaused = true;
        if (snippetStartedAtMs > 0)
        {
            int elapsed = (int)Math.Max(0, Environment.TickCount64 - snippetStartedAtMs);
            snippetRemainingMs = Math.Max(0, snippetRemainingMs - elapsed);
            snippetStartedAtMs = 0;
        }
        CancelSnippetTimer();
        gainProvider?.SetImmediateGain(0f);
        try { output?.Pause(); } catch { }
    }

    public void Resume()
    {
        if (disposed || !holdPaused) return;
        holdPaused = false;
        if (muted || currentTrackKey == null) return;
        int token = Volatile.Read(ref playToken);
        if (snippetRemainingMs <= 0)
            snippetRemainingMs = Math.Max(SnippetMs, lastRequestedDurationMs);

        if (activeSession == null || activeSession.Faulted)
        {
            int nextToken = Interlocked.Increment(ref playToken);
            _ = StartTrackAsync(currentTrackKey, nextToken);
            return;
        }

        try
        {
            PauseMainIfNeeded();
            gainProvider?.RampTo(1f, ResumeFadeMs);
            output?.Play();
            ScheduleSnippetStop(token, snippetRemainingMs);
        }
        catch
        {
            // Keep UI responsive even if audio device is unavailable.
        }
    }

    public void ToggleMute()
    {
        if (disposed) return;
        muted = !muted;
        _ = PersistMuteAsync(muted);
        ui(() => StateChanged?.Invoke());

        if (muted)
        {
            int token = Interlocked.Increment(ref playToken);
            CancelSnippetTimer();
            _ = FadeOutAndCloseSessionAsync(0, token);
            return;
        }

        if (currentTrackKey == null || holdPaused) return;
        if (snippetRemainingMs <= 0)
            snippetRemainingMs = Math.Max(SnippetMs, lastRequestedDurationMs);
        int playTok = Interlocked.Increment(ref playToken);
        _ = StartTrackAsync(currentTrackKey, playTok);
    }

    public async Task StopAsync()
    {
        int token = Interlocked.Increment(ref playToken);
        currentTrackKey = null;
        holdPaused = false;
        snippetRemainingMs = 0;
        lastRequestedDurationMs = 0;
        CancelSnippetTimer();

        await FadeOutAndCloseSessionAsync(FadeOutMs, token);
        await DisposeOutputAsync();
        ResumeMainIfNeeded();
    }

    private async Task PersistMuteAsync(bool value)
    {
        try { await store.WriteAsync("recap-audio", new RecapAudioState(value)); }
        catch { /* Persistence errors never block playback. */ }
    }

    private void OnMainEngineChanged()
    {
        if (pausedMainPlayer && mainEngine.Playing)
            pausedMainPlayer = false;
    }

    private void PauseMainIfNeeded()
    {
        if (!pausedMainPlayer && mainEngine.Playing)
        {
            pausedMainPlayer = true;
            mainEngine.Pause();
        }
    }

    private void ResumeMainIfNeeded()
    {
        if (!pausedMainPlayer) return;
        pausedMainPlayer = false;
        if (!mainEngine.Playing)
            mainEngine.Toggle();
    }

    private void CancelSnippetTimer()
    {
        var cts = snippetCts;
        snippetCts = null;
        snippetStartedAtMs = 0;
        if (cts == null) return;
        try { cts.Cancel(); } catch { }
        cts.Dispose();
    }

    private void ScheduleSnippetStop(int token, int delayMs)
    {
        CancelSnippetTimer();
        if (delayMs <= 0 || disposed) return;
        var cts = snippetCts = new CancellationTokenSource();
        snippetStartedAtMs = Environment.TickCount64;
        snippetRemainingMs = delayMs;
        var ct = cts.Token;

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(delayMs, ct);
                if (ct.IsCancellationRequested || disposed || holdPaused || token != Volatile.Read(ref playToken)) return;
                snippetRemainingMs = 0;
                snippetStartedAtMs = 0;
                await FadeOutAndCloseSessionAsync(FadeOutMs, token);
            }
            catch (OperationCanceledException) { }
        }, CancellationToken.None);
    }

    private async Task StartTrackAsync(string trackKey, int token)
    {
        await gate.WaitAsync();
        PreviewSession? session = null;
        try
        {
            if (disposed || token != Volatile.Read(ref playToken) || muted || holdPaused) return;
            await CloseSessionCoreAsync();

            var cts = new CancellationTokenSource();
            var (reader, net) = await OpenDecoderForTrackKeyAsync(trackKey, cts.Token);
            if (disposed || token != Volatile.Read(ref playToken) || muted || holdPaused)
            {
                cts.Cancel();
                net?.Cancel();
                reader.Dispose();
                net?.Dispose();
                cts.Dispose();
                return;
            }

            double durationSec = reader.TotalTime.TotalSeconds;
            if (double.IsFinite(durationSec) && durationSec > 1.0)
            {
                double startSec = Math.Clamp(durationSec * ratio, 0, Math.Max(0, durationSec - lastRequestedDurationMs / 1000.0)) + position;
                try { reader.CurrentTime = TimeSpan.FromSeconds(startSec); } catch { }
            }

            await EnsureOutputAsync(reader.WaveFormat);
            if (disposed || token != Volatile.Read(ref playToken) || muted || holdPaused || output == null || gainProvider == null)
            {
                cts.Cancel();
                net?.Cancel();
                reader.Dispose();
                net?.Dispose();
                cts.Dispose();
                return;
            }

            session = new PreviewSession(reader, net, cts);
            activeSession = session;
            gainProvider.SetSource(reader);
            gainProvider.SetImmediateGain(0f);

            PauseMainIfNeeded();
            int fadeMs = snippetStarted ? ResumeFadeMs : FadeInMs;
            snippetStarted = true;
            gainProvider.RampTo(1f, fadeMs);
            output.Play();

            int rem = snippetRemainingMs > 0 ? snippetRemainingMs : Math.Max(SnippetMs, lastRequestedDurationMs);
            ScheduleSnippetStop(token, rem);
        }
        catch (Exception error)
        {
            SessionLog.Write("recap.audio", "failed", trackKey, error: error);
            if (session != null) session.Faulted = true;
        }
        finally
        {
            gate.Release();
        }
    }

    private async Task<(MediaFoundationReader Reader, HttpRangeStream? Network)> OpenDecoderForTrackKeyAsync(string trackKey, CancellationToken token)
    {
        var library = getLibrary();
        var options = new MediaFoundationReader.MediaFoundationReaderSettings { RequestFloatOutput = true, SingleReaderObject = true };

        if (trackKey.StartsWith("youtube:", StringComparison.Ordinal))
        {
            string videoId = trackKey["youtube:".Length..];
            if (string.IsNullOrWhiteSpace(videoId)) throw new IOException("Identificador de pista no válido.");

            var saved = library.SavedSongs.FirstOrDefault(s => s.Song.VideoId == videoId);
            if (saved?.LocalAudio is { } local)
            {
                var path = await host.CallAsync<AssetPath>("resolveAsset", new { id = local.Asset.Id });
                token.ThrowIfCancellationRequested();
                return (new MediaFoundationReader(path.Path, options), null);
            }

            string streamUrl = $"http://127.0.0.1:{host.Port}/api/music/youtube/{Uri.EscapeDataString(videoId)}/stream";
            var net = new HttpRangeStream(api.Http, streamUrl);
            using var cancelReg = token.Register(net.Cancel);
            try
            {
                var streamReader = new StreamMediaFoundationReader(FragmentedMp4Stream.Open(net), options, "audio/mp4", "openfy.m4a");
                return (streamReader, net);
            }
            catch
            {
                net.Cancel();
                net.Dispose();
                throw;
            }
        }

        var track = library.Tracks.FirstOrDefault(t => t.Id == trackKey)
            ?? throw new IOException("Pista no encontrada en la biblioteca.");
        var original = await host.CallAsync<AssetPath>("resolveAsset", new { id = track.Original.Id });
        token.ThrowIfCancellationRequested();
        try
        {
            return (new MediaFoundationReader(original.Path, options), null);
        }
        catch when (track.Mobile != null && track.Mobile.Id != track.Original.Id)
        {
            var mobile = await host.CallAsync<AssetPath>("resolveAsset", new { id = track.Mobile.Id });
            token.ThrowIfCancellationRequested();
            return (new MediaFoundationReader(mobile.Path, options), null);
        }
    }

    // Independent session. Never touch the queue, Recap's mute preference, or the main deck's decoder.
    internal async Task PlayProfileClipAsync(string video, int start, CancellationToken cancellation, Action<double>? report = null)
    {
        if (!SocialContract.Video(video) || !SocialContract.ValidCue(start)) throw new ArgumentException();
        var (source, stream) = await Task.Run(() => OpenDecoderForTrackKeyAsync("youtube:" + video, cancellation), cancellation);
        using var network = stream;
        using var reader = source;
        using var registration = cancellation.Register(() => network?.Cancel());
        cancellation.ThrowIfCancellationRequested();
        await Task.Run(() => reader.CurrentTime = TimeSpan.FromSeconds(start), cancellation);
        var duration = reader.TotalTime.TotalSeconds - start;
        if (!double.IsFinite(duration) || duration <= 0) throw new IOException("Duración no disponible.");
        await using var device = await new WasapiPlayerBuilder()
            .WithSharedMode().WithDefaultDeviceStreamRouting().WithLatency(80).WithMmcssThreadPriority("Audio").BuildAsync();
        cancellation.ThrowIfCancellationRequested();
        int rate = device.DeviceMixFormat is { SampleRate: >= 8000 } mix ? mix.SampleRate : 48000;
        var gain = new GainWaveProvider(rate);
        var window = new ProfileWindow(reader);
        gain.SetSource(window);
        gain.SetImmediateGain(1);
        device.Init(gain);
        device.Volume = (float)Math.Clamp(mainEngine.Volume, 0, 1);
        device.Play();
        try
        {
            double length = Math.Min(SocialContract.ClipSeconds, duration);
            var clock = System.Diagnostics.Stopwatch.StartNew();
            while (length - clock.Elapsed.TotalSeconds > 0)
            {
                var delay = Math.Clamp((length - clock.Elapsed.TotalSeconds) * 1000, 1, SocialContract.ProgressMs);
                await Task.Delay(TimeSpan.FromMilliseconds(delay), cancellation);
                report?.Invoke(Math.Min(window.SecondsRead, clock.Elapsed.TotalSeconds));
            }
        }
        finally { gain.SetSource(null); }
    }

    private sealed class ProfileWindow(IWaveProvider source) : IWaveProvider
    {
        private int remaining = source.WaveFormat.AverageBytesPerSecond * SocialContract.ClipSeconds;
        internal double SecondsRead => SocialContract.ClipSeconds - (double)Volatile.Read(ref remaining) / WaveFormat.AverageBytesPerSecond;
        public WaveFormat WaveFormat => source.WaveFormat;
        public int Read(byte[] buffer, int offset, int count) => Read(buffer.AsSpan(offset, count));
        public int Read(Span<byte> buffer)
        {
            if (remaining <= 0) return 0;
            int size = source.Read(buffer[..Math.Min(buffer.Length, remaining)]);
            remaining -= size;
            return size;
        }
    }

    internal async Task<byte[]> ExportClipAsync(string key, int cue, int durationMs, CancellationToken cancellation)
    {
        var (reader, network) = await OpenDecoderForTrackKeyAsync(key, cancellation);
        using (network)
        using (reader)
        using (var memory = new MemoryStream())
        {
            double seconds = reader.TotalTime.TotalSeconds;
            reader.CurrentTime = TimeSpan.FromSeconds(Math.Min(seconds * cue / 1000, Math.Max(0, seconds - durationMs / 1000.0)));
            var format = reader.WaveFormat;
            var buffer = new byte[format.BlockAlign * 4096];
            int remaining = (int)(format.SampleRate * (durationMs / 1000.0)) * format.BlockAlign;
            using (var writer = new WaveFileWriter(memory, format))
            {
                while (remaining > 0)
                {
                    cancellation.ThrowIfCancellationRequested();
                    int n = reader.Read(buffer, 0, Math.Min(buffer.Length, remaining));
                    if (n == 0) break;
                    writer.Write(buffer, 0, n);
                    remaining -= n;
                }
            }
            return memory.ToArray();
        }
    }

    private async Task EnsureOutputAsync(WaveFormat sourceFormat)
    {
        if (output != null && gainProvider != null) return;

        var player = await new WasapiPlayerBuilder()
            .WithSharedMode()
            .WithDefaultDeviceStreamRouting()
            .WithLatency(100)
            .WithMmcssThreadPriority("Audio")
            .BuildAsync();

        int mixRate = player.DeviceMixFormat is { SampleRate: >= 8000 } mix ? mix.SampleRate : 48000;
        var provider = new GainWaveProvider(mixRate);
        player.Init(provider);
        player.Volume = (float)Math.Clamp(mainEngine.Volume, 0, 1);

        output = player;
        gainProvider = provider;
    }

    private async Task FadeOutAndCloseSessionAsync(int fadeMs, int expectedToken)
    {
        if (fadeMs > 0 && activeSession != null && gainProvider != null && output?.PlaybackState == PlaybackState.Playing)
        {
            gainProvider.RampTo(0f, fadeMs);
            try { await Task.Delay(fadeMs); } catch { }
            if (expectedToken != Volatile.Read(ref playToken) && !disposed) return;
        }

        await gate.WaitAsync();
        try { await CloseSessionCoreAsync(); }
        finally { gate.Release(); }
    }

    private Task CloseSessionCoreAsync()
    {
        try { output?.Pause(); } catch { }
        gainProvider?.SetSource(null);
        var session = activeSession;
        activeSession = null;
        if (session != null)
        {
            try { session.Cancellation.Cancel(); } catch { }
            try { session.Network?.Cancel(); } catch { }
            try { session.Reader.Dispose(); } catch { }
            try { session.Network?.Dispose(); } catch { }
            try { session.Cancellation.Dispose(); } catch { }
        }
        snippetStarted = false;
        return Task.CompletedTask;
    }

    private async Task DisposeOutputAsync()
    {
        await gate.WaitAsync();
        try
        {
            await CloseSessionCoreAsync();
            if (output != null)
            {
                try { await output.DisposeAsync(); } catch { }
                output = null;
            }
            gainProvider = null;
        }
        finally
        {
            gate.Release();
        }
    }

    public async ValueTask DisposeAsync()
    {
        if (disposed) return;
        disposed = true;
        mainEngine.Changed -= OnMainEngineChanged;
        await StopAsync();
        gate.Dispose();
    }

    private sealed class PreviewSession(MediaFoundationReader reader, HttpRangeStream? network, CancellationTokenSource cancellation)
    {
        public MediaFoundationReader Reader { get; } = reader;
        public HttpRangeStream? Network { get; } = network;
        public CancellationTokenSource Cancellation { get; } = cancellation;
        public volatile bool Faulted;
    }

    /// <summary>
    /// Thread-safe stereo IEEE float provider adapting <see cref="DeckChannel"/> with sample-accurate linear gain ramps.
    /// </summary>
    private sealed class GainWaveProvider(int sampleRate) : IWaveProvider
    {
        private readonly Lock sourceLock = new();
        private DeckChannel? channel;
        private double currentGain;
        private double targetGain;
        private double gainStep;
        private int rampSamplesRemaining;
        private double[] scratchL = new double[2048];
        private double[] scratchR = new double[2048];

        public WaveFormat WaveFormat { get; } = WaveFormat.CreateIeeeFloatWaveFormat(sampleRate, 2);

        public void SetSource(IWaveProvider? source)
        {
            DeckChannel? next = source == null ? null : new DeckChannel(source);
            lock (sourceLock) channel = next;
        }

        public void SetImmediateGain(float gain)
        {
            double clamped = Math.Clamp(gain, 0f, 1f);
            lock (sourceLock)
            {
                currentGain = targetGain = clamped;
                gainStep = 0;
                rampSamplesRemaining = 0;
            }
        }

        public void RampTo(float gain, int durationMs)
        {
            double clamped = Math.Clamp(gain, 0f, 1f);
            if (durationMs <= 0) { SetImmediateGain(gain); return; }
            lock (sourceLock)
            {
                targetGain = clamped;
                int frames = Math.Max(1, (int)Math.Round(sampleRate * (durationMs / 1000.0)));
                gainStep = (clamped - currentGain) / frames;
                rampSamplesRemaining = frames;
            }
        }

        public int Read(byte[] buffer, int offset, int count) => Read(buffer.AsSpan(offset, count));

        public int Read(Span<byte> dest)
        {
            dest.Clear();
            int count = dest.Length;
            DeckChannel? active;
            double g, step;
            int rem;
            double tgt;
            lock (sourceLock)
            {
                active = channel;
                g = currentGain;
                step = gainStep;
                rem = rampSamplesRemaining;
                tgt = targetGain;
            }

            if (active == null) return count;

            int frames = count / 8;
            if (frames <= 0) return count;
            if (scratchL.Length < frames)
            {
                scratchL = new double[frames];
                scratchR = new double[frames];
            }

            var outL = scratchL.AsSpan(0, frames);
            var outR = scratchR.AsSpan(0, frames);
            active.RenderSubBlock(frames, sampleRate, 1.0, 1.0, outL, outR);

            var floats = MemoryMarshal.Cast<byte, float>(dest[..(frames * 8)]);
            for (int f = 0; f < frames; f++)
            {
                if (rem > 0)
                {
                    g += step;
                    rem--;
                    if (rem == 0) g = tgt;
                }
                double gain = Math.Clamp(g, 0.0, 1.0);
                int idx = f * 2;
                floats[idx] = (float)(outL[f] * gain);
                floats[idx + 1] = (float)(outR[f] * gain);
            }

            lock (sourceLock)
            {
                if (ReferenceEquals(channel, active))
                {
                    currentGain = g;
                    rampSamplesRemaining = rem;
                }
            }
            return count;
        }
    }
}
