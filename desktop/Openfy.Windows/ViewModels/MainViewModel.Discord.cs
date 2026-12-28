using Openfy.Core;
using Openfy.Windows.Services;

namespace Openfy.Windows.ViewModels;

public sealed partial class MainViewModel
{
    private DiscordPresenceService? discord;
    private bool presenceReady, presenceStarted, presenceClosing;
    private long lastAudioPresenceSequence, presenceSequence;
    private PlaybackPresenceSnapshot? presenceTrack;
    private AudioPlaybackSnapshot? pendingAudioPresence;
    private string discordStatus = "Desactivado";
    internal static string SocialFlag => Path.Combine(StateDirectory(), "social-connected");
    private bool socialSigned = File.Exists(SocialFlag);
    private bool socialPrivate, socialEnabled;
    private long socialUntil;
    private string? presenceSource;
    private readonly SocialSelection socialSelection = new();
    internal bool SocialSigned => socialSigned;
    internal long SocialManual { get; private set; }
    private void ManualControl() { SocialManual++; Notify(nameof(SocialManual)); }
    internal void ApplySocialStatus(bool signed, bool hidden, bool enabled, long expires, long epoch)
    {
        socialSigned = signed;
        socialPrivate = hidden;
        socialSelection.Privacy(signed && hidden, epoch);
        socialEnabled = enabled;
        var remaining = Math.Clamp(expires - DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(), 0, 65_000);
        socialUntil = Environment.TickCount64 + remaining;
        UpdateDiscordPermission();
    }
    private void UpdateDiscordPermission()
    {
        var allow = !socialSelection.Withheld && SocialContract.DiscordAllowed(Settings.DiscordPresenceEnabled, socialSigned, socialPrivate,
            socialEnabled, socialUntil, Environment.TickCount64, presenceSource);
        if (socialSelection.Withheld || presenceSource is not (null or "youtube")) discord?.HideSelection();
        else discord?.SetEnabled(allow, socialSigned ? socialUntil : long.MaxValue);
        if (Settings.DiscordPresenceEnabled && !allow) DiscordStatus = presenceSource == "local" ? "Archivo local oculto" : "Actividad privada";
    }
    public string DiscordStatus { get => discordStatus; private set { if (discordStatus == value) return; discordStatus = value; Notify(); } }

    public void InitializeDiscord(bool automated, Func<IDiscordPresenceTransport>? factory = null)
    {
        if (automated || discord != null || presenceClosing) return;
        discord = new(factory ?? (() => new DiscordRpcTransport()));
        discord.StatusChanged += status => ui(() => {
            if (presenceClosing) return;
            DiscordStatus = status switch {
                DiscordPresenceStatus.Connected => "Conectado", DiscordPresenceStatus.Waiting => "Esperando Discord",
                DiscordPresenceStatus.Error => "Error de conexión", _ => "Desactivado"
            };
        });
        UpdateDiscordPermission();
        if (presenceTrack != null) PublishDiscord(pendingAudioPresence);
        if (DiscordStatus == "Desactivado" && Settings.DiscordPresenceEnabled) DiscordStatus = "Esperando Discord";
    }
    public async Task SetDiscordPresenceAsync(bool enabled)
    {
        if (Settings.DiscordPresenceEnabled == enabled) return;
        Settings.DiscordPresenceEnabled = enabled;
        DiscordStatus = enabled && discord != null ? "Esperando Discord" : "Desactivado";
        UpdateDiscordPermission();
        await PersistAsync();
    }
    private void BeginDiscordSelection(SongRow row, int generation, bool autoplay)
    {
        socialSelection.Select(row.Key, row.Entry.QueueId);
        presenceSource = row.Entry.Source;
        if (presenceSource == "local") UpdateDiscordPermission();
        Engine.InvalidateSelection(generation);
        presenceReady = false; pendingAudioPresence = null; lastAudioPresenceSequence = 0;
        if (autoplay) presenceStarted = true;
        var original = row.Entry.Source == "youtube" ? FindSaved(row.Entry.Song?.VideoId)?.Song : null;
        presenceTrack = new(generation, ++presenceSequence, row.Key, PlaybackPresenceState.Loading, row.Title, row.Artist, row.Album,
            DiscordPresencePolicy.PublicArtwork(row.Entry, original), 0, row.Duration, DateTimeOffset.UtcNow);
        if (presenceSource == "youtube") discord?.Submit(presenceTrack);
        UpdateDiscordPermission();
    }
    private void PromoteDiscordSelection(SongRow row, int generation, bool autoplay)
    {
        socialSelection.Select(row.Key, row.Entry.QueueId);
        presenceSource = row.Entry.Source;
        if (presenceSource == "local") UpdateDiscordPermission();
        presenceReady = false; pendingAudioPresence = null; lastAudioPresenceSequence = 0;
        if (autoplay) presenceStarted = true;
        var original = row.Entry.Source == "youtube" ? FindSaved(row.Entry.Song?.VideoId)?.Song : null;
        var state = autoplay ? PlaybackPresenceState.Playing : PlaybackPresenceState.Paused;
        presenceTrack = new(generation, ++presenceSequence, row.Key, state, row.Title, row.Artist, row.Album,
            DiscordPresencePolicy.PublicArtwork(row.Entry, original), Position, Duration > 0 ? Duration : row.Duration, DateTimeOffset.UtcNow);
        if (presenceSource == "youtube") discord?.Submit(presenceTrack);
        UpdateDiscordPermission();
    }
    private void OnAudioPresence(AudioPlaybackSnapshot audio)
    {
        if (presenceClosing || audio.Generation != selectionGeneration || audio.Sequence <= lastAudioPresenceSequence) return;
        lastAudioPresenceSequence = audio.Sequence; pendingAudioPresence = audio;
        if (!presenceReady) return;
        PublishDiscord(audio);
        if (audio.State == PlaybackPresenceState.Failed && !(Current is { } failed && TryRecover(failed, audio.Generation, Position))) {
            SessionLog.Write("audio.playback", "failed", Current?.Key, detail: audio.Error);
            ShowPlaybackError(I18n.Explain("play", AlertReason.Unknown));
        }
        if (audio.State == PlaybackPresenceState.Ended) { SampleListening(); _ = RunAsync(() => AdvanceAsync(1, true, audio.Generation)); }
    }
    private void CompleteDiscordSelection(int generation)
    {
        if (generation != selectionGeneration) return;
        presenceReady = true;
        var audio = Engine.CapturePresence();
        if (audio.Generation == generation) {
            lastAudioPresenceSequence = Math.Max(lastAudioPresenceSequence, audio.Sequence);
            pendingAudioPresence = audio; PublishDiscord(audio);
            if (audio.State == PlaybackPresenceState.Ended) _ = RunAsync(() => AdvanceAsync(1, true, audio.Generation));
        }
        else if (presenceTrack != null && presenceTrack.Generation == generation && presenceTrack.State != PlaybackPresenceState.Loading && presenceStarted && !presenceClosing)
        {
            var fallback = new AudioPlaybackSnapshot(generation, 0, Engine.Playing ? PlaybackPresenceState.Playing : PlaybackPresenceState.Paused, Position, Duration > 0 ? Duration : presenceTrack.Duration, DateTimeOffset.UtcNow);
            pendingAudioPresence = fallback;
            PublishDiscord(fallback);
        }
    }
    private void FailDiscordSelection(int generation)
    {
        if (generation != selectionGeneration || presenceTrack == null) return;
        presenceReady = false;
        if (presenceSource == "youtube") discord?.Submit(presenceTrack with { Sequence = ++presenceSequence, State = PlaybackPresenceState.Failed, CapturedAt = DateTimeOffset.UtcNow });
    }
    private void PublishDiscord(AudioPlaybackSnapshot? audio)
    {
        if (presenceTrack == null || audio == null || !presenceReady || !presenceStarted || presenceClosing || audio.Generation != presenceTrack.Generation) return;
        if (presenceSource == "youtube") discord?.Submit(presenceTrack with { Sequence = ++presenceSequence, State = audio.State, Position = audio.Position, Duration = audio.Duration, CapturedAt = audio.CapturedAt });
        UpdateDiscordPermission();
    }
    internal async Task CloseDiscordAsync()
    {
        presenceClosing = true;
        if (discord != null) { await discord.DisposeAsync(); discord = null; }
    }
}
