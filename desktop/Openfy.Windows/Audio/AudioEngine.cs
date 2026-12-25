using System.Runtime.InteropServices;
using NAudio.Wave;
using Openfy.Core;

namespace Openfy.Windows.Audio;

public sealed class AudioEngine(BackendClient api) : IAsyncDisposable
{
    private WasapiPlayer? output;
    private DeckMixerProvider? mixer;
    private EffectsProvider? effects;
    private volatile bool outputFaulted;

    private CancellationTokenSource? monitorCts;
    private Task? monitorTask;
    private readonly SemaphoreSlim monitorWake = new(0, 1);

    private DeckSession? activeDeck;
    private DeckSession? outgoingDeck;
    private long outgoingForGeneration;
    private DeckSession? preparedDeck;
    private DeckSession? volatileActiveDeck;
    private long lastCompletedGeneration;

    private CancellationTokenSource? prepareCts;
    private bool hasPrepareInFlight;
    private long prepareInFlightGen;
    private double pendingNextNormDb;
    private long pendingNextNormGeneration;

    private AudioEffectsSettings effectSettings = Equalizer.Default();
    private double normalizationDb;
    private readonly object effectsLock = new();
    private readonly object stateLock = new();
    private readonly SemaphoreSlim transition = new(1, 1);

    private long offsetBits;
    private long durationBits;
    private long pausedPositionBits;
    private volatile bool playing;
    private volatile bool buffering;
    internal volatile VideoStartGate? VideoStart;
    private volatile bool disposed;

    private long requestedGeneration, activeGeneration, presenceSequence;
    private AudioPlaybackSnapshot presence = new(0, 0, PlaybackPresenceState.Idle, 0, 0, DateTimeOffset.UtcNow);

    public event Action<AudioPlaybackSnapshot>? PresenceChanged;

    public AudioPlaybackSnapshot CapturePresence()
    {
        var current = Volatile.Read(ref presence);
        return current with { Position = Position, Duration = Duration, CapturedAt = DateTimeOffset.UtcNow };
    }

    public void InvalidateSelection(long generation)
    {
        long previous;
        do
        {
            previous = Volatile.Read(ref requestedGeneration);
            if (previous >= generation) return;
        }
        while (Interlocked.CompareExchange(ref requestedGeneration, generation, previous) != previous);
    }

    private void Report(PlaybackPresenceState state, string? error = null)
    {
        var value = new AudioPlaybackSnapshot(activeGeneration, Interlocked.Increment(ref presenceSequence), state, Position, Duration, DateTimeOffset.UtcNow, error);
        Volatile.Write(ref presence, value);
        PresenceChanged?.Invoke(value);
        Changed?.Invoke();
    }

    public AudioAnalyzer Analyzer { get; } = new();
    public bool Playing { get => playing; private set => playing = value; }
    public bool Buffering { get => buffering; private set => buffering = value; }

    public double Duration
    {
        get => BitConverter.Int64BitsToDouble(Volatile.Read(ref durationBits));
        private set => Volatile.Write(ref durationBits, BitConverter.DoubleToInt64Bits(value));
    }

    public double Volume { get; private set; } = .75;

    public double Position
    {
        get
        {
            if (!Playing) return BitConverter.Int64BitsToDouble(Volatile.Read(ref pausedPositionBits));
            var active = Volatile.Read(ref volatileActiveDeck);
            if (active == null) return BitConverter.Int64BitsToDouble(Volatile.Read(ref offsetBits));
            return Math.Min(Duration, active.Offset + active.Channel.ConsumedSourceSeconds);
        }
    }

    /// <summary>
    /// Seconds between a sample counted by <see cref="Position"/> and the moment it leaves the
    /// speakers: Position counts samples handed to the 100 ms shared-mode WASAPI buffer. The
    /// requested buffer is used until a measured device figure replaces it (music videos need
    /// the audible time to stay within 80 ms of the picture).
    /// </summary>
    public double OutputLatency => output != null && !outputFaulted ? OutputBufferMs / 1000.0 : 0;

    /// <summary>The audible position: <see cref="Position"/> minus the output latency while playing, never negative.</summary>
    public double AudiblePosition => Playing ? Math.Max(0, Position - OutputLatency) : Position;

    private const int OutputBufferMs = 100;

    public bool IsTransitionActive => mixer?.IsTransitionActive ?? false;

    /// <summary>Rendered progress (0..1) of the crossfade into <paramref name="generation"/>; false once it is gone.</summary>
    public bool TryGetTransitionProgress(long generation, out double progress)
    {
        progress = 0;
        return mixer?.TryGetTransitionProgress(generation, out progress) ?? false;
    }

    public event Action? Ended;
    public event Action<string>? Failed;
    public event Action? Changed;
    public event Action<long>? TransitionStarted;
    public event Action<long>? TransitionCompleted;

    // Media Foundation seeks and WASAPI initialization can block even when opening
    // a local file. Keep the entire transition (including disposal) off the UI.
    // normalizationDb is the loudness gain of the track being opened; it is applied from the first sample.
    public Task OpenAsync(string source, bool remote, double position, bool autoplay, long generation = 0, double? normalizationDb = null)
    {
        if (generation == 0) generation = Interlocked.Increment(ref requestedGeneration);
        else InvalidateSelection(generation);
        return Task.Run(() => OpenCoreAsync(source, remote, position, autoplay, generation, normalizationDb));
    }

    public Task PrepareNextAsync(string source, bool remote, double startPositionSec, double normalizationDb, long incomingGeneration, TransitionPlan plan)
    {
        ArgumentNullException.ThrowIfNull(plan);
        // Register cancellation synchronously before yielding to the decoder worker.
        return PrepareNextCoreAsync(source, remote, startPositionSec, normalizationDb, incomingGeneration, plan);
    }

    /// <summary>Seconds between the planned start of the last mix and the moment it sounded.</summary>
    public double TransitionLateSeconds => mixer?.StartedLateSeconds ?? 0;

    /// <summary>Linear level of the outgoing song when the last mix started.</summary>
    public double TransitionOutgoingLevel => mixer?.StartedOutgoingLevel ?? 0;

    /// <summary>Starts the prepared song with <paramref name="plan"/> instead of waiting for its cue. False when that song
    /// is not the prepared one any more, or its mix already started.</summary>
    public bool StartPreparedNow(long generation, TransitionPlan plan)
    {
        ArgumentNullException.ThrowIfNull(plan);
        lock (stateLock)
        {
            return !disposed && preparedDeck is { } prepared && prepared.Generation == generation && activeDeck != null
                && activeDeck.Generation == Volatile.Read(ref requestedGeneration)
                && mixer != null && mixer.TryStartScheduledNow(plan);
        }
    }

    /// <summary>Next level of the current song, one every <see cref="EndingWatch.SampleMs"/> of playback. One reader at a time.</summary>
    public bool TryReadLevel(out long generation, out double positionSec, out double rms)
    {
        var active = Volatile.Read(ref volatileActiveDeck);
        generation = active?.Generation ?? 0;
        positionSec = rms = 0;
        if (active == null || !active.Channel.TryReadLevel(out positionSec, out rms)) return false;
        positionSec += active.Offset;
        return true;
    }

    public void SetNextNormalizationGain(double db, long incomingGeneration)
    {
        double cleanDb = DeckChannel.SanitizeNormDb(db);
        bool forceLimiter = false;
        bool updateLimiter = false;

        lock (stateLock)
        {
            if (preparedDeck != null && preparedDeck.Generation == incomingGeneration)
            {
                preparedDeck.NormalizationDb = cleanDb;
                preparedDeck.Channel.SetNormalizationGain(cleanDb);
                return;
            }

            if (hasPrepareInFlight && prepareInFlightGen == incomingGeneration)
            {
                pendingNextNormGeneration = incomingGeneration;
                pendingNextNormDb = cleanDb;
                return;
            }

            if (activeDeck != null && activeDeck.Generation == incomingGeneration)
            {
                activeDeck.NormalizationDb = cleanDb;
                activeDeck.Channel.SetNormalizationGain(cleanDb);
                forceLimiter = IsTransitionActive || Math.Abs(cleanDb) >= 0.005;
                updateLimiter = true;
            }
        }

        if (updateLimiter)
        {
            lock (effectsLock) this.normalizationDb = cleanDb;
            effects?.SetForceLimiter(forceLimiter);
        }
    }

    // Called under stateLock. A render-side handoff can precede monitor notification.
    private DeckSession? DetachPreparedDeck(out DeckSession? promoted)
    {
        promoted = null;
        var old = preparedDeck;
        if (old != null && activeDeck != null)
        {
            if (mixer != null && !mixer.TryCancelScheduledTransition())
            {
                // The render claim is definitive, even before HasStarted is published.
                // A superseding open/stop owns cleanup if promotion is no longer valid.
                promoted = PromoteClaimedDeckLocked();
                return null;
            }
            effects?.SetForceLimiter(Math.Abs(activeDeck.NormalizationDb) >= 0.005);
        }
        preparedDeck = null;
        return old;
    }

    internal long ActiveGeneration => Volatile.Read(ref activeGeneration);

    public void CancelPreparedNext()
    {
        CancellationTokenSource? oldCts;
        DeckSession? oldPrepared;
        DeckSession? promoted;
        lock (stateLock)
        {
            oldCts = prepareCts;
            prepareCts = null;
            hasPrepareInFlight = false;
            oldPrepared = DetachPreparedDeck(out promoted);
        }

        NotifyPromotion(promoted);
        try { oldCts?.Cancel(); }
        catch (ObjectDisposedException) { }
        if (oldPrepared != null) _ = Task.Run(() => DisposeDeckAsync(oldPrepared));
    }

    public void CancelTransition()
    {
        if (!Playing)
        {
            AbortActiveTransitionOnPause();
            return;
        }

        mixer?.CancelTransition();
        WakeMonitor();
    }

    private async Task OpenCoreAsync(string source, bool remote, double position, bool autoplay, long generation, double? trackNormalizationDb)
    {
        await transition.WaitAsync();
        CancellationTokenSource? deckCts = null;
        MediaFoundationReader? reader = null;
        HttpRangeStream? net = null;
        try
        {
            if (disposed || generation != Volatile.Read(ref requestedGeneration)) return;
            await StopDecksAsync(keepOutput: true);

            double openNormDb;
            lock (effectsLock)
            {
                if (trackNormalizationDb is { } trackGain) normalizationDb = DeckChannel.SanitizeNormDb(trackGain);
                openNormDb = normalizationDb;
            }

            Volatile.Write(ref activeGeneration, generation);
            Buffering = true;
            Report(PlaybackPresenceState.Loading);

            deckCts = new();
            var token = deckCts.Token;
            (reader, net) = await OpenDecoderAsync(source, remote, token, VideoStart?.Generation == generation);

            if (disposed || generation != Volatile.Read(ref requestedGeneration))
            {
                await DisposeRawDecoderAsync(reader, net, deckCts);
                return;
            }

            double dur = reader.TotalTime.TotalSeconds;
            double off = Math.Clamp(position, 0, Math.Max(0, dur - .01));
            Duration = dur;
            Volatile.Write(ref offsetBits, BitConverter.DoubleToInt64Bits(off));
            Volatile.Write(ref pausedPositionBits, BitConverter.DoubleToInt64Bits(off));
            Analyzer.Reset(off);
            if (off > 0) reader.CurrentTime = TimeSpan.FromSeconds(off);

            await EnsureOutputAsync();

            var buffer = new LockFreeWaveBuffer(reader.WaveFormat, TimeSpan.FromSeconds(2.5));
            var channel = new DeckChannel(buffer, openNormDb, generation);
            var deck = new DeckSession(generation, dur, off, openNormDb, buffer, channel, reader, net, deckCts);
            reader = null; net = null; deckCts = null;

            lock (stateLock)
            {
                activeDeck = deck;
                Volatile.Write(ref volatileActiveDeck, deck);
            }

            effects!.SetForceLimiter(Math.Abs(openNormDb) >= 0.005);
            mixer!.SetActiveDeck(deck.Channel);

            if (disposed || generation != Volatile.Read(ref requestedGeneration))
            {
                await StopDecksAsync(keepOutput: true);
                return;
            }

            deck.Producer = Task.Run(() => ProduceAsync(deck), deck.Cancellation.Token);
            Playing = autoplay;
            if (!autoplay) Buffering = false;
            Report(autoplay ? PlaybackPresenceState.Buffering : PlaybackPresenceState.Paused);
            WakeMonitor();
        }
        catch (Exception error)
        {
            Buffering = false;
            await DisposeRawDecoderAsync(reader, net, deckCts);
            await StopDecksAsync(keepOutput: true);
            if (generation == Volatile.Read(ref requestedGeneration)) Report(PlaybackPresenceState.Failed, error.Message);
            throw;
        }
        finally
        {
            transition.Release();
        }
    }

    private async Task PrepareNextCoreAsync(string source, bool remote, double startPositionSec, double normDb, long incomingGeneration, TransitionPlan plan)
    {
        if (disposed) return;

        CancellationTokenSource? oldCts;
        DeckSession? oldPrepared;
        DeckSession? promoted;
        var myCts = new CancellationTokenSource();
        double initialNorm = DeckChannel.SanitizeNormDb(normDb);

        lock (stateLock)
        {
            if (disposed) { myCts.Dispose(); return; }
            oldCts = prepareCts;
            oldPrepared = DetachPreparedDeck(out promoted);
            prepareCts = myCts;
            hasPrepareInFlight = true;
            prepareInFlightGen = incomingGeneration;
            pendingNextNormGeneration = incomingGeneration;
            pendingNextNormDb = initialNorm;
        }

        NotifyPromotion(promoted);
        MediaFoundationReader? reader = null;
        HttpRangeStream? net = null;
        DeckSession? prepared = null;
        var token = myCts.Token;
        await Task.CompletedTask.ConfigureAwait(ConfigureAwaitOptions.ForceYielding);

        try
        {
            try { oldCts?.Cancel(); }
            catch (ObjectDisposedException) { }
            if (oldPrepared != null) await DisposeDeckAsync(oldPrepared);

            (reader, net) = await OpenDecoderAsync(source, remote, token);
            if (token.IsCancellationRequested || disposed)
            {
                await DisposeRawDecoderAsync(reader, net, null);
                return;
            }

            double dur = reader.TotalTime.TotalSeconds;
            // Seek past any delay already known at decoder open. The mixer compensates
            // the remaining prebuffer and scheduling time against the actual source clock.
            double late = plan.Kind == "none" ? 0 : Math.Max(0, Position - plan.OutgoingStartSec);
            double off = Math.Clamp(startPositionSec + late * plan.InitialPlaybackRate, 0, Math.Max(0, dur - .01));
            if (off > 0) reader.CurrentTime = TimeSpan.FromSeconds(off);

            double resolvedNorm;
            lock (stateLock)
            {
                resolvedNorm = hasPrepareInFlight && prepareCts == myCts && pendingNextNormGeneration == incomingGeneration
                    ? pendingNextNormDb
                    : initialNorm;
            }

            var buffer = new LockFreeWaveBuffer(reader.WaveFormat, TimeSpan.FromSeconds(2.5));
            var channel = new DeckChannel(buffer, resolvedNorm, incomingGeneration);
            var deckCts = new CancellationTokenSource();
            prepared = new DeckSession(incomingGeneration, dur, off, resolvedNorm, buffer, channel, reader, net, deckCts);
            reader = null; net = null;

            prepared.Producer = Task.Run(() => ProduceAsync(prepared), prepared.Cancellation.Token);

            // Pre-buffer initial audio so transition starts without an underrun glitch.
            while (!token.IsCancellationRequested && !disposed)
            {
                if (prepared.Buffer.BufferedSeconds >= 0.15 || prepared.Eof || prepared.ProducerFaulted) break;
                await Task.Delay(15, token);
            }

            if (token.IsCancellationRequested || disposed)
            {
                await DisposeDeckAsync(prepared);
                prepared = null;
                return;
            }

            if (prepared.ProducerFaulted)
                throw new IOException(prepared.FaultMessage ?? "Preload producer faulted.");

            bool installed = false;
            lock (stateLock)
            {
                if (!disposed && !token.IsCancellationRequested && prepareCts == myCts
                    && activeDeck != null && mixer != null && !activeDeck.HasReportedEnd
                    && activeDeck.Generation == Volatile.Read(ref requestedGeneration))
                {
                    if (pendingNextNormGeneration == incomingGeneration)
                    {
                        prepared.NormalizationDb = pendingNextNormDb;
                        prepared.Channel.SetNormalizationGain(pendingNextNormDb);
                    }
                    preparedDeck = prepared;
                    effects?.SetForceLimiter(plan.Kind != "none" || Math.Abs(prepared.NormalizationDb) >= 0.005
                        || Math.Abs(activeDeck.NormalizationDb) >= 0.005);
                    mixer.ScheduleTransition(activeDeck.Channel, prepared.Channel, plan, activeDeck.Offset,
                        Math.Max(0, off - startPositionSec));
                    hasPrepareInFlight = false;
                    prepareCts = null;
                    installed = true;
                }
                else if (prepareCts == myCts)
                {
                    hasPrepareInFlight = false;
                    prepareCts = null;
                }
            }

            if (!installed)
            {
                await DisposeDeckAsync(prepared);
                prepared = null;
                return;
            }

            WakeMonitor();
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested || disposed)
        {
            await DisposeRawDecoderAsync(reader, net, null);
            if (prepared != null) await DisposeDeckAsync(prepared);
        }
        catch
        {
            await DisposeRawDecoderAsync(reader, net, null);
            if (prepared != null) await DisposeDeckAsync(prepared);
            lock (stateLock)
            {
                if (ReferenceEquals(prepareCts, myCts))
                {
                    hasPrepareInFlight = false;
                    prepareCts = null;
                }
            }
            throw;
        }
        finally
        {
            lock (stateLock)
            {
                if (ReferenceEquals(prepareCts, myCts))
                {
                    hasPrepareInFlight = false;
                    prepareCts = null;
                }
            }
            myCts.Dispose();
        }
    }

    private async Task<(MediaFoundationReader Reader, HttpRangeStream? Network)> OpenDecoderAsync(string source, bool remote, CancellationToken token, bool video = false)
    {
        return await Task.Run(() =>
        {
            token.ThrowIfCancellationRequested();
            var options = new MediaFoundationReader.MediaFoundationReaderSettings { RequestFloatOutput = true, SingleReaderObject = true };
            if (!remote) return (new MediaFoundationReader(source, options), (HttpRangeStream?)null);

            var net = new HttpRangeStream(api.Http, source);
            using var cancelReg = token.Register(net.Cancel);
            try
            {
                var streamReader = new StreamMediaFoundationReader(FragmentedMp4Stream.Open(net, video), options, "audio/mp4", "openfy.m4a");
                return (streamReader, (HttpRangeStream?)net);
            }
            catch
            {
                net.Cancel();
                net.Dispose();
                throw;
            }
        }, token);
    }

    private async Task EnsureOutputAsync()
    {
        if (output != null && !outputFaulted) return;

        if (output != null)
        {
            await StopMonitorAsync();
            await output.DisposeAsync();
            output = null;
            mixer = null;
            lock (effectsLock) effects = null;
            outputFaulted = false;
        }

        var player = await new WasapiPlayerBuilder()
            .WithSharedMode()
            .WithDefaultDeviceStreamRouting()
            .WithLatency(OutputBufferMs)
            .WithMmcssThreadPriority("Audio")
            .BuildAsync();

        int mixRate = player.DeviceMixFormat is { SampleRate: >= 8000 } mix ? mix.SampleRate : 48000;
        var deckMixer = new DeckMixerProvider(mixRate);
        var processed = new EffectsProvider(deckMixer);
        lock (effectsLock)
        {
            processed.SetEffects(effectSettings);
            processed.SetNormalizationGain(0);
            effects = processed;
        }

        player.Init(new AnalysisProvider(processed, Analyzer));
        player.Volume = (float)Volume;
        player.PlaybackStopped += (_, args) =>
        {
            if (args.Exception != null && !disposed)
            {
                outputFaulted = true;
                Fail(args.Exception.Message, Volatile.Read(ref activeGeneration));
            }
        };

        mixer = deckMixer;
        output = player;
        monitorCts = new CancellationTokenSource();
        monitorTask = Task.Run(() => MonitorAsync(monitorCts.Token));
    }

    private async Task ProduceAsync(DeckSession deck)
    {
        var reader = deck.Decoder;
        var pending = deck.Buffer;
        var token = deck.Cancellation.Token;
        int chunk = reader.WaveFormat.BlockAlign * Math.Max(1, reader.WaveFormat.SampleRate / 10);
        var bytes = new byte[chunk];
        long decoded = 0;

        try
        {
            while (!token.IsCancellationRequested)
            {
                if (pending.BufferedSeconds > 1.5 || pending.FreeBytes < bytes.Length)
                {
                    await Task.Delay(Playing ? 200 : 250, token);
                    continue;
                }

                int count = reader.Read(bytes, 0, bytes.Length);
                token.ThrowIfCancellationRequested();
                if (count == 0)
                {
                    if (decoded == 0) throw new IOException("El decodificador terminó antes de iniciar el audio.");
                    deck.Channel.MarkEof();
                    deck.Eof = true;
                    WakeMonitor();
                    return;
                }

                decoded += count;
                bool firstBuffer = pending.BufferedSeconds < .15;
                int offsetBytes = 0;
                while (offsetBytes < count && !token.IsCancellationRequested)
                {
                    int added = pending.AddSamples(bytes.AsSpan(offsetBytes, count - offsetBytes));
                    offsetBytes += added;
                    if (offsetBytes < count) await Task.Delay(25, token);
                }
                if (firstBuffer && pending.BufferedSeconds >= .15 && VideoStart?.Generation == deck.Generation) WakeMonitor();
            }
        }
        catch (OperationCanceledException) { }
        catch (Exception error)
        {
            if (!token.IsCancellationRequested)
            {
                deck.FaultMessage = error.Message;
                deck.ProducerFaulted = true;
                if (ReferenceEquals(deck, Volatile.Read(ref volatileActiveDeck)))
                    Fail(error.Message, deck.Generation);
                WakeMonitor();
            }
        }
    }

    private async Task MonitorAsync(CancellationToken token)
    {
        try
        {
            while (!token.IsCancellationRequested)
            {
                await ProcessCompletedTransitionsAsync();
                await TickMonitorAsync();
                await WaitMonitorAsync(Playing ? 40 : 250, token);
            }
        }
        catch (OperationCanceledException) { }
        catch (Exception error)
        {
            if (!token.IsCancellationRequested) Fail(error.Message, Volatile.Read(ref activeGeneration));
        }
    }

    private async Task ProcessCompletedTransitionsAsync()
    {
        var currentMixer = mixer;
        if (currentMixer == null) return;

        while (currentMixer.ConsumeTransitionCompleted(out long completedGen))
        {
            // A gapless cut publishes both notifications in the same render callback.
            PromoteRenderedDeck(currentMixer);
            DeckSession? retiring = null;
            bool forceLim;
            bool fireCompleted = false;
            lock (stateLock)
            {
                if (outgoingDeck != null && outgoingForGeneration == completedGen)
                {
                    retiring = outgoingDeck;
                    outgoingDeck = null;
                    outgoingForGeneration = 0;
                }
                forceLim = currentMixer.IsTransitionActive || (activeDeck != null && Math.Abs(activeDeck.NormalizationDb) >= 0.005);
                if (completedGen > lastCompletedGeneration)
                {
                    lastCompletedGeneration = completedGen;
                    fireCompleted = true;
                }
            }

            if (retiring != null) await DisposeDeckAsync(retiring);
            effects?.SetForceLimiter(forceLim);
            if (fireCompleted) TransitionCompleted?.Invoke(completedGen);
        }
    }

    private void PromoteRenderedDeck(DeckMixerProvider currentMixer)
    {
        DeckSession? promoted;
        lock (stateLock)
        {
            if (preparedDeck == null || !currentMixer.HasStarted(preparedDeck.Channel)) return;
            promoted = PromoteClaimedDeckLocked();
        }
        NotifyPromotion(promoted);
    }

    private DeckSession? PromoteClaimedDeckLocked()
    {
        if (preparedDeck == null || activeDeck == null
            || !ReferenceEquals(activeDeck, Volatile.Read(ref volatileActiveDeck))
            || activeDeck.Generation != Volatile.Read(ref requestedGeneration)) return null;

        var incoming = preparedDeck;
        preparedDeck = null;
        var staleOutgoing = outgoingDeck;
        outgoingDeck = activeDeck;
        outgoingForGeneration = incoming.Generation;
        activeDeck = incoming;
        Volatile.Write(ref volatileActiveDeck, incoming);
        Volatile.Write(ref activeGeneration, incoming.Generation);
        InvalidateSelection(incoming.Generation);
        Duration = incoming.Duration;
        Volatile.Write(ref offsetBits, BitConverter.DoubleToInt64Bits(incoming.Offset));
        double position = incoming.Offset + incoming.Channel.ConsumedSourceSeconds;
        Volatile.Write(ref pausedPositionBits, BitConverter.DoubleToInt64Bits(position));
        Buffering = false;
        Analyzer.Reset(position);
        lock (effectsLock) normalizationDb = incoming.NormalizationDb;
        if (staleOutgoing != null) _ = Task.Run(() => DisposeDeckAsync(staleOutgoing));
        return incoming;
    }

    private void NotifyPromotion(DeckSession? incoming)
    {
        if (incoming == null) return;
        TransitionStarted?.Invoke(incoming.Generation);
        Report(Playing ? PlaybackPresenceState.Playing : PlaybackPresenceState.Paused);
    }

    private async Task TickMonitorAsync()
    {
        var currentOutput = output;
        var currentMixer = mixer;
        if (currentOutput == null || currentMixer == null) return;

        PromoteRenderedDeck(currentMixer);
        DeckSession? active;
        DeckSession? prepared;
        lock (stateLock)
        {
            active = activeDeck;
            prepared = preparedDeck;
        }

        if (prepared != null && prepared.ProducerFaulted)
        {
            bool detached = false;
            DeckSession? promoted = null;
            lock (stateLock)
            {
                if (ReferenceEquals(preparedDeck, prepared))
                    detached = DetachPreparedDeck(out promoted) != null;
            }
            NotifyPromotion(promoted);
            if (detached) await DisposeDeckAsync(prepared);
            prepared = null;
        }

        if (active == null) return;

        if (active.ProducerFaulted && active.FaultMessage != null)
        {
            Fail(active.FaultMessage, active.Generation);
            return;
        }

        if (Playing)
        {
            if (!ReferenceEquals(active, Volatile.Read(ref volatileActiveDeck))) return;
            bool wasBuffering = Buffering;
            double bufferedSec = active.Buffer.BufferedSeconds;
            bool starved = bufferedSec < .02 && !active.Eof;
            if (starved)
            {
                if (!Playing || !ReferenceEquals(active, Volatile.Read(ref volatileActiveDeck))) return;
                if (currentOutput.PlaybackState == PlaybackState.Playing) currentOutput.Pause();
                Buffering = true;
            }
            else if (bufferedSec >= .15 || active.Eof)
            {
                if (VideoStart?.CanStart(active.Generation, Environment.TickCount64) == false) return;
                if (!Playing || !ReferenceEquals(active, Volatile.Read(ref volatileActiveDeck))) return;
                if (currentOutput.PlaybackState != PlaybackState.Playing) currentOutput.Play();
                Buffering = false;
            }
            if (wasBuffering != Buffering && Playing && ReferenceEquals(active, Volatile.Read(ref volatileActiveDeck)))
                Report(Buffering ? PlaybackPresenceState.Buffering : PlaybackPresenceState.Playing);
        }

        bool activeDrained = active.Eof && active.Buffer.BufferedBytes == 0 && !active.Channel.HasBufferedSamples;

        // Natural end only when the active deck drains completely with no prepared transition taking over.
        if (Playing && activeDrained && !active.HasReportedEnd && prepared == null)
        {
            bool fireEnded = false;
            lock (stateLock)
            {
                if (Playing && ReferenceEquals(activeDeck, active) && preparedDeck == null && !active.HasReportedEnd
                    && active.Generation == Volatile.Read(ref activeGeneration)
                    && active.Generation == Volatile.Read(ref requestedGeneration))
                {
                    active.HasReportedEnd = true;
                    Volatile.Write(ref pausedPositionBits, BitConverter.DoubleToInt64Bits(Duration));
                    Playing = false;
                    Buffering = false;
                    currentOutput.Pause();
                    fireEnded = true;
                }
            }

            if (fireEnded)
            {
                Report(PlaybackPresenceState.Ended);
                Ended?.Invoke();
            }
        }
    }

    private async Task WaitMonitorAsync(int milliseconds, CancellationToken token)
    {
        try { await monitorWake.WaitAsync(milliseconds, token); }
        catch (OperationCanceledException) when (!token.IsCancellationRequested) { }
    }

    private void WakeMonitor()
    {
        try
        {
            if (monitorWake.CurrentCount == 0) monitorWake.Release();
        }
        catch (SemaphoreFullException) { }
        catch (ObjectDisposedException) { }
    }

    private void Fail(string message, long generation)
    {
        if (generation != Volatile.Read(ref activeGeneration) || generation != Volatile.Read(ref requestedGeneration)) return;

        Volatile.Write(ref pausedPositionBits, BitConverter.DoubleToInt64Bits(Position));
        Playing = false;
        Buffering = false;
        output?.Pause();

        DeckSession? active;
        DeckSession? retiring = null;
        lock (stateLock)
        {
            active = activeDeck;
            if (mixer != null && mixer.IsTransitionActive)
            {
                mixer.AbortTransition();
                retiring = outgoingDeck;
                outgoingDeck = null;
                outgoingForGeneration = 0;
            }
        }

        active?.Cancellation.Cancel();
        active?.Network?.Cancel();
        if (retiring != null) _ = Task.Run(() => DisposeDeckAsync(retiring));

        Report(PlaybackPresenceState.Failed, message);
        Failed?.Invoke(message);
    }

    public void Toggle()
    {
        if (output == null) return;
        if (Playing) { Pause(); return; }
        Playing = true;
        output.Play();
        Report(Buffering ? PlaybackPresenceState.Buffering : PlaybackPresenceState.Playing);
        WakeMonitor();
    }

    public void Pause()
    {
        VideoStart?.Release();
        Volatile.Write(ref pausedPositionBits, BitConverter.DoubleToInt64Bits(Position));
        Playing = false;
        Buffering = false;
        output?.Pause();
        if (mixer != null) PromoteRenderedDeck(mixer);
        AbortActiveTransitionOnPause();
        var state = Volatile.Read(ref presence).State;
        // Ended drives automatic advance. Pausing at the end of the queue must not trigger it again.
        if (state == PlaybackPresenceState.Ended) return;
        Report(state is PlaybackPresenceState.Failed or PlaybackPresenceState.Idle ? state : PlaybackPresenceState.Paused);
    }

    private void AbortActiveTransitionOnPause()
    {
        DeckSession? retiring = null;
        long completedGen = 0;
        bool fireCompleted = false;
        bool forceLimiter = false;

        lock (stateLock)
        {
            if (mixer == null) return;
            bool wasMixing = mixer.IsTransitionActive;
            mixer.AbortTransition(); // Also reset tempo during post-overlap recovery.
            if (!wasMixing) return;
            retiring = outgoingDeck;
            outgoingDeck = null;
            outgoingForGeneration = 0;
            if (activeDeck != null)
            {
                completedGen = activeDeck.Generation;
                forceLimiter = Math.Abs(activeDeck.NormalizationDb) >= 0.005;
                if (completedGen > lastCompletedGeneration)
                {
                    lastCompletedGeneration = completedGen;
                    fireCompleted = true;
                }
            }
        }

        effects?.SetForceLimiter(forceLimiter);
        if (retiring != null) _ = Task.Run(() => DisposeDeckAsync(retiring));
        if (fireCompleted) TransitionCompleted?.Invoke(completedGen);
    }

    /// <summary>Equalizer and normalization switch of this device; applies to the playing track with a short ramp.</summary>
    public void SetEffects(AudioEffectsSettings settings)
    {
        lock (effectsLock)
        {
            effectSettings = Equalizer.Sanitize(settings);
            effects?.SetEffects(effectSettings);
        }
    }

    /// <summary>Loudness gain (dB) of the current track; 0 when normalization is off or unknown.</summary>
    public void SetNormalizationGain(double db)
    {
        double cleanDb = DeckChannel.SanitizeNormDb(db);
        lock (effectsLock) normalizationDb = cleanDb;

        DeckSession? active;
        lock (stateLock)
        {
            active = activeDeck;
            if (active != null)
            {
                active.NormalizationDb = cleanDb;
                active.Channel.SetNormalizationGain(cleanDb);
            }
        }

        effects?.SetForceLimiter(IsTransitionActive || Math.Abs(cleanDb) >= 0.005);
    }

    public void SetVolume(double value)
    {
        Volume = Math.Clamp(value, 0, 1);
        if (output != null) output.Volume = (float)Volume;
    }

    private async Task StopMonitorAsync()
    {
        var cts = monitorCts;
        var task = monitorTask;
        monitorCts = null;
        monitorTask = null;
        cts?.Cancel();
        if (task != null)
        {
            try { await task; }
            catch (OperationCanceledException) { }
        }
        cts?.Dispose();
    }

    private async Task StopDecksAsync(bool keepOutput)
    {
        Playing = false;
        Buffering = false;
        Volatile.Write(ref volatileActiveDeck, null);
        mixer?.SetActiveDeck(null);
        output?.Pause();
        while (mixer?.ConsumeTransitionCompleted(out _) == true) { }

        CancellationTokenSource? oldPrepCts;
        DeckSession? dActive;
        DeckSession? dOutgoing;
        DeckSession? dPrepared;

        lock (stateLock)
        {
            oldPrepCts = prepareCts;
            prepareCts = null;
            hasPrepareInFlight = false;

            dActive = activeDeck;
            dOutgoing = outgoingDeck;
            dPrepared = preparedDeck;
            activeDeck = null;
            outgoingDeck = null;
            outgoingForGeneration = 0;
            preparedDeck = null;
            Volatile.Write(ref volatileActiveDeck, null);
        }

        try { oldPrepCts?.Cancel(); }
        catch (ObjectDisposedException) { }

        if (!keepOutput)
        {
            await StopMonitorAsync();
            if (output != null)
            {
                await output.DisposeAsync();
                output = null;
            }
            mixer = null;
            lock (effectsLock) effects = null;
        }

        await DisposeDeckAsync(dActive);
        await DisposeDeckAsync(dOutgoing);
        await DisposeDeckAsync(dPrepared);

        Duration = 0;
        Volatile.Write(ref offsetBits, 0);
        Volatile.Write(ref pausedPositionBits, 0);
    }

    private static async Task DisposeDeckAsync(DeckSession? deck)
    {
        if (deck == null) return;
        deck.Cancellation.Cancel();
        deck.Network?.Cancel();
        if (deck.Producer != null)
        {
            try { await deck.Producer; }
            catch (OperationCanceledException) { }
        }
        deck.Decoder.Dispose();
        deck.Network?.Dispose();
        deck.Cancellation.Dispose();
    }

    private static Task DisposeRawDecoderAsync(MediaFoundationReader? reader, HttpRangeStream? net, CancellationTokenSource? cts)
    {
        cts?.Cancel();
        net?.Cancel();
        reader?.Dispose();
        net?.Dispose();
        cts?.Dispose();
        return Task.CompletedTask;
    }

    public async Task StopAsync()
    {
        if (disposed) return;
        await transition.WaitAsync();
        try
        {
            await StopDecksAsync(keepOutput: false);
            Report(PlaybackPresenceState.Idle);
        }
        finally
        {
            transition.Release();
        }
    }

    public async ValueTask DisposeAsync()
    {
        disposed = true;
        await transition.WaitAsync();
        try
        {
            await StopDecksAsync(keepOutput: false);
            Analyzer.Dispose();
            monitorWake.Dispose();
        }
        finally
        {
            transition.Release();
        }
    }

    private sealed class DeckSession(
        long generation,
        double duration,
        double offset,
        double normalizationDb,
        LockFreeWaveBuffer buffer,
        DeckChannel channel,
        MediaFoundationReader decoder,
        HttpRangeStream? network,
        CancellationTokenSource cancellation)
    {
        public long Generation { get; } = generation;
        public double Duration { get; } = duration;
        public double Offset { get; } = offset;
        public double NormalizationDb { get; set; } = normalizationDb;
        public LockFreeWaveBuffer Buffer { get; } = buffer;
        public DeckChannel Channel { get; } = channel;
        public MediaFoundationReader Decoder { get; } = decoder;
        public HttpRangeStream? Network { get; } = network;
        public CancellationTokenSource Cancellation { get; } = cancellation;
        public Task? Producer { get; set; }
        public volatile bool Eof;
        public volatile bool ProducerFaulted;
        public string? FaultMessage;
        public volatile bool HasReportedEnd;
    }

    /// <summary>
    /// Lock-free single-producer/single-consumer ring buffer connecting <see cref="ProduceAsync"/>
    /// to <see cref="DeckChannel"/> on the WASAPI render thread. Zero locks, zero padding on underrun.
    /// </summary>
    private sealed class LockFreeWaveBuffer : IWaveProvider, IDeckFrameBuffer
    {
        private readonly int frameSize;
        private readonly int capacityBytes;
        private readonly byte[] ring;
        private long writeTotalBytes;
        private long readTotalBytes;

        public LockFreeWaveBuffer(WaveFormat format, TimeSpan duration)
        {
            WaveFormat = format;
            frameSize = Math.Max(4, format.BlockAlign);
            int capacityFrames = Math.Max(1024, (int)Math.Ceiling(duration.TotalSeconds * format.SampleRate));
            capacityBytes = capacityFrames * frameSize;
            ring = new byte[capacityBytes];
        }

        public WaveFormat WaveFormat { get; }

        public int BufferedBytes => (int)Math.Max(0, Volatile.Read(ref writeTotalBytes) - Volatile.Read(ref readTotalBytes));
        public double BufferedSeconds => (double)BufferedBytes / WaveFormat.AverageBytesPerSecond;
        public int FreeBytes => capacityBytes - BufferedBytes;

        public int AddSamples(ReadOnlySpan<byte> source)
        {
            long w = Volatile.Read(ref writeTotalBytes);
            long r = Volatile.Read(ref readTotalBytes);
            int free = capacityBytes - (int)(w - r);
            int toWrite = Math.Min(source.Length, free) / frameSize * frameSize;
            if (toWrite <= 0) return 0;

            int writeOffset = (int)(w % capacityBytes);
            int first = Math.Min(toWrite, capacityBytes - writeOffset);
            source[..first].CopyTo(ring.AsSpan(writeOffset, first));
            if (toWrite > first) source.Slice(first, toWrite - first).CopyTo(ring.AsSpan(0, toWrite - first));

            Volatile.Write(ref writeTotalBytes, w + toWrite);
            return toWrite;
        }

        public int Read(byte[] buffer, int offset, int count) => Read(buffer.AsSpan(offset, count));

        public long SkipFrames(long frames)
        {
            long read = Volatile.Read(ref readTotalBytes);
            long available = (Volatile.Read(ref writeTotalBytes) - read) / frameSize;
            long skipped = Math.Min(frames, available);
            Volatile.Write(ref readTotalBytes, read + skipped * frameSize);
            return skipped;
        }

        public int Read(Span<byte> dest)
        {
            int requested = dest.Length / frameSize * frameSize;
            if (requested <= 0) return 0;

            long r = Volatile.Read(ref readTotalBytes);
            long w = Volatile.Read(ref writeTotalBytes);
            int avail = (int)Math.Min(requested, Math.Max(0, w - r));
            avail = avail / frameSize * frameSize;
            if (avail <= 0) return 0;

            int readOffset = (int)(r % capacityBytes);
            int first = Math.Min(avail, capacityBytes - readOffset);
            ring.AsSpan(readOffset, first).CopyTo(dest[..first]);
            if (avail > first) ring.AsSpan(0, avail - first).CopyTo(dest.Slice(first, avail - first));

            Volatile.Write(ref readTotalBytes, r + avail);
            return avail;
        }
    }

    private sealed class AnalysisProvider(IWaveProvider source, AudioAnalyzer analyzer) : IWaveProvider
    {
        public WaveFormat WaveFormat => source.WaveFormat;
        public int Read(Span<byte> data)
        {
            int count = source.Read(data);
            analyzer.Add(data[..count], WaveFormat.Channels, WaveFormat.SampleRate);
            return count;
        }
        public int Read(byte[] data, int offset, int count) => Read(data.AsSpan(offset, count));
    }
}
