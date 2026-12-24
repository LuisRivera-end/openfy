using System.Collections.Concurrent;
using Openfy.Core;
using Openfy.Windows.Services;

namespace Openfy.Windows.ViewModels;

/// <summary>One entry of the equalizer preset list: a built-in preset or one saved by the user.</summary>
public sealed record EqualizerPresetItem(string Id, string Name, bool Custom);

/// <summary>GET api/music/youtube/{videoId}/loudness</summary>
public sealed record YouTubeLoudness(double? LoudnessDb);

/// <summary>
/// Equalizer and "Ajustar volumen" model for the settings section. Every method updates
/// <see cref="Settings"/>, applies the change to the playing audio, raises <see cref="AudioEffectsChanged"/>
/// (and the general SettingsChanged) and persists; slider drags are persisted after a short pause.
/// </summary>
public sealed partial class MainViewModel
{
    private static readonly TimeSpan EffectsPersistDelay = TimeSpan.FromMilliseconds(300);
    private CancellationTokenSource? effectsPersist;
    private double trackLoudnessDb, preparedNextLoudnessDb;
    private readonly ConcurrentDictionary<string, Task<double?>> youtubeLoudness = new();

    /// <summary>Raised after any equalizer or normalization change (UI thread).</summary>
    public event Action? AudioEffectsChanged;
    /// <summary>Current equalizer and normalization settings. Treat as read-only: it is replaced on every change.</summary>
    public AudioEffectsSettings AudioEffects => Settings.AudioEffects;
    /// <summary>Built-in presets followed by the user's own, in display order.</summary>
    public IReadOnlyList<EqualizerPresetItem> EqualizerPresets =>
        Equalizer.Presets.Select(preset => new EqualizerPresetItem(preset.Id, preset.Name, false))
            .Concat(Settings.AudioEffects.CustomPresets.Select(preset => new EqualizerPresetItem(preset.Id, preset.Name, true))).ToArray();
    /// <summary>Name of the selected preset; "Manual" for hand-edited bands.</summary>
    public string EqualizerPresetName => EqualizerPresets.FirstOrDefault(preset => preset.Id == Settings.AudioEffects.Equalizer.PresetId)?.Name ?? I18n.T("settings.equalizer.manual");
    public bool EqualizerEnabled => Settings.AudioEffects.Equalizer.Enabled;
    public bool NormalizeVolume => Settings.AudioEffects.Normalize;
    public string TransitionMode => AudioEffects.TransitionMode;
    public double CrossfadeSeconds => AudioEffects.CrossfadeSeconds;
    public bool SmartDuration => AudioEffects.SmartDuration;

    public void SetEqualizerEnabled(bool enabled) => Edit(effects => effects.Equalizer.Enabled = enabled);

    /// <summary>Loads a built-in or custom preset into the bands and preamp. "manual" and unknown ids are ignored.</summary>
    public void SelectEqualizerPreset(string id) => Edit(effects =>
    {
        if (Equalizer.PresetSettings(id, effects.CustomPresets) is not { } preset) return;
        effects.Equalizer.Bands = preset.Bands; effects.Equalizer.Preamp = preset.Preamp; effects.Equalizer.PresetId = id; effects.Equalizer.Enabled = true;
    });

    /// <summary>Sets one band (0..9, 32 Hz to 16 kHz) to <paramref name="db"/> (clamped to ±12, 0.1 steps); the preset becomes "manual".</summary>
    public void SetEqualizerBand(int index, double db)
    {
        if (index < 0 || index >= Equalizer.BandCount) return;
        Edit(effects => { effects.Equalizer.Bands[index] = Equalizer.SanitizeGain(db); effects.Equalizer.PresetId = Equalizer.ManualPresetId; effects.Equalizer.Enabled = true; }, persistDelayed: true);
    }

    /// <summary>Sets the preamp (±12 dB); the preset becomes "manual".</summary>
    public void SetEqualizerPreamp(double db)
        => Edit(effects => { effects.Equalizer.Preamp = Equalizer.SanitizeGain(db, Equalizer.MaxPreampDb); effects.Equalizer.PresetId = Equalizer.ManualPresetId; effects.Equalizer.Enabled = true; }, persistDelayed: true);

    /// <summary>Flat bands, 0 dB preamp, preset "Plano". The on/off switch is not touched.</summary>
    public void ResetEqualizer() => Edit(effects =>
    {
        effects.Equalizer.Bands = new double[Equalizer.BandCount]; effects.Equalizer.Preamp = 0; effects.Equalizer.PresetId = Equalizer.FlatPresetId;
    });

    /// <summary>Saves the current bands and preamp as a custom preset and selects it. Error is a localized message, or null on success.</summary>
    public (string? Id, string? Error) SaveEqualizerPreset(string name)
    {
        var effects = Settings.AudioEffects;
        string clean = CleanPresetName(name);
        if (clean.Length == 0) return (null, I18n.T("settings.equalizer.errors.nameRequired"));
        if (effects.CustomPresets.Count >= Equalizer.MaxCustomPresets) return (null, I18n.T("settings.equalizer.errors.full", ("max", Equalizer.MaxCustomPresets)));
        if (NameInUse(effects, clean, null)) return (null, I18n.T("settings.equalizer.errors.duplicate"));
        string id = "custom-" + Guid.NewGuid().ToString("N")[..12];
        Edit(next =>
        {
            next.CustomPresets.Add(new() { Id = id, Name = clean, Bands = (double[])next.Equalizer.Bands.Clone(), Preamp = next.Equalizer.Preamp });
            next.Equalizer.PresetId = id; next.Equalizer.Enabled = true;
        });
        return (id, null);
    }

    /// <summary>Renames a custom preset. Returns a localized error message, or null on success.</summary>
    public string? RenameEqualizerPreset(string id, string name)
    {
        var effects = Settings.AudioEffects;
        if (effects.CustomPresets.All(preset => preset.Id != id)) return I18n.T("settings.equalizer.errors.missing");
        string clean = CleanPresetName(name);
        if (clean.Length == 0) return I18n.T("settings.equalizer.errors.nameRequired");
        if (NameInUse(effects, clean, id)) return I18n.T("settings.equalizer.errors.duplicate");
        Edit(next => next.CustomPresets.First(preset => preset.Id == id).Name = clean);
        return null;
    }

    /// <summary>Deletes a custom preset. When it was selected the bands stay as they are and the preset becomes "manual".</summary>
    public void DeleteEqualizerPreset(string id) => Edit(effects =>
    {
        if (effects.CustomPresets.RemoveAll(preset => preset.Id == id) > 0 && effects.Equalizer.PresetId == id) effects.Equalizer.PresetId = Equalizer.ManualPresetId;
    });

    /// <summary>"Ajustar volumen": per-track loudness normalization to -16 LUFS.</summary>
    public void SetNormalize(bool enabled)
    {
        Edit(effects => effects.Normalize = enabled);
        ApplyNormalization();
    }

    public void SetTransitionMode(string mode)
    {
        Edit(effects => effects.TransitionMode = MixAnalysis.SanitizeTransitionMode(mode));
        failedPreload = null;
        InvalidatePreparedNext();
        if (TransitionMode == "off") Engine.CancelTransition();
        RefreshStreamAnalysis();
    }

    public void SetCrossfadeSeconds(double seconds)
    {
        Edit(effects => effects.CrossfadeSeconds = MixAnalysis.SanitizeCrossfadeSeconds(seconds), persistDelayed: true);
        failedPreload = null;
        InvalidatePreparedNext();
    }

    public void SetSmartDuration(bool enabled)
    {
        Edit(effects => effects.SmartDuration = enabled);
        RefreshStreamAnalysis();
        failedPreload = null;
        InvalidatePreparedNext();
    }

    private static string CleanPresetName(string? name)
        => Equalizer.SanitizePresetName(name ?? "");

    private static bool NameInUse(AudioEffectsSettings effects, string name, string? exceptId)
        => Equalizer.PresetNameTaken(name, effects.CustomPresets, exceptId: exceptId);

    private void Edit(Action<AudioEffectsSettings> change, bool persistDelayed = false)
    {
        var next = Settings.AudioEffects.Clone();
        change(next);
        Settings.AudioEffects = next; // the setter sanitizes
        Engine.SetEffects(Settings.AudioEffects);
        AudioEffectsChanged?.Invoke(); NotifySettingsChanged();
        if (persistDelayed) _ = PersistEffectsLaterAsync();
        else { effectsPersist?.Cancel(); _ = RunAsync(PersistAsync); }
    }

    private async Task PersistEffectsLaterAsync()
    {
        effectsPersist?.Cancel();
        var cancellation = effectsPersist = new CancellationTokenSource();
        try { await Task.Delay(EffectsPersistDelay, cancellation.Token); }
        catch (OperationCanceledException) { return; }
        await RunAsync(PersistAsync);
    }

    // ---- Per-track loudness gain ----

    /// <summary>
    /// Resolves the normalization gain of the track about to open and returns the gain to open it with
    /// (0 when normalization is off). A YouTube track whose loudness is not cached yet opens at 0 dB;
    /// the gain is applied with the engine's ramp when it arrives, if still current.
    /// </summary>
    private Task<double> PrepareNormalizationAsync(SongRow row, int own)
    {
        trackLoudnessDb = 0;
        if (row.Entry.Source == "youtube")
        {
            // The audible recording sets the loudness: a counterpart clip in video mode, otherwise the song.
            if (!Settings.AudioEffects.Normalize || AudibleVideoId(row.Entry) is not { } videoId) return Task.FromResult(0d);
            var fetch = youtubeLoudness.GetOrAdd(videoId, FetchYouTubeLoudnessAsync);
            // Never delay playback: open at the cached value (or 0 dB) and ramp when the answer arrives.
            if (fetch.IsCompletedSuccessfully) trackLoudnessDb = Loudness.YouTubeNormalizationGain(fetch.Result);
            else _ = ApplyLateLoudnessAsync(fetch, own);
        }
        else trackLoudnessDb = Loudness.NormalizationGain(FindTrack(row.Entry.TrackId)?.Loudness);
        return Task.FromResult(Settings.AudioEffects.Normalize ? trackLoudnessDb : 0);
    }

    private async Task<double?> FetchYouTubeLoudnessAsync(string videoId)
    {
        try { return (await Api.GetAsync<YouTubeLoudness>($"api/music/youtube/{Uri.EscapeDataString(videoId)}/loudness")).LoudnessDb; }
        catch (Exception failure)
        {
            youtubeLoudness.TryRemove(videoId, out _); // not cached: the next play tries again
            SessionLog.Write("audio.loudness", "failed", error: failure);
            throw;
        }
    }

    private async Task ApplyLateLoudnessAsync(Task<double?> fetch, int own)
    {
        double? loudnessDb;
        try { loudnessDb = await fetch; } catch { return; }
        if (own != selectionGeneration) return;
        trackLoudnessDb = Loudness.YouTubeNormalizationGain(loudnessDb);
        if (Settings.AudioEffects.Normalize) Engine.SetNormalizationGain(trackLoudnessDb);
    }

    /// <summary>A late loudness answer may have arrived while the engine was still opening and been overwritten by the open value.</summary>
    private void ReconcileNormalization(double openedWith)
    {
        double wanted = Settings.AudioEffects.Normalize ? trackLoudnessDb : 0;
        if (wanted != openedWith) Engine.SetNormalizationGain(wanted);
    }

    /// <summary>Re-evaluates the gain of the current track after the normalization switch changed.</summary>
    private void ApplyNormalization()
    {
        if (!Settings.AudioEffects.Normalize)
        {
            Engine.SetNormalizationGain(0);
            if (preparedNextGeneration > 0) Engine.SetNextNormalizationGain(0, preparedNextGeneration);
            return;
        }
        if (Current is { } row && engineKey == row.Key)
        {
            if (row.Entry.Source == "youtube")
            {
                if (row.Entry.Song?.VideoId is { } videoId)
                    _ = ApplyLateLoudnessAsync(youtubeLoudness.GetOrAdd(videoId, FetchYouTubeLoudnessAsync), selectionGeneration);
            }
            else
            {
                trackLoudnessDb = Loudness.NormalizationGain(FindTrack(row.Entry.TrackId)?.Loudness);
                Engine.SetNormalizationGain(trackLoudnessDb);
            }
        }
        if (preparedNextGeneration > 0 && preparedNextRow is { } nextRow)
        {
            int nextGen = (int)preparedNextGeneration;
            var fetch = PrepareNextNormalizationAsync(nextRow, nextGen);
            if (fetch.IsCompletedSuccessfully) Engine.SetNextNormalizationGain(fetch.Result, preparedNextGeneration);
        }
    }

    private Task<double> PrepareNextNormalizationAsync(SongRow row, int nextGen)
    {
        double gain = 0;
        if (row.Entry.Source == "youtube")
        {
            if (!Settings.AudioEffects.Normalize || row.Entry.Song?.VideoId is not { } videoId)
            {
                if (nextGen == preparedNextGeneration) preparedNextLoudnessDb = 0;
                return Task.FromResult(0d);
            }
            var fetch = youtubeLoudness.GetOrAdd(videoId, FetchYouTubeLoudnessAsync);
            if (fetch.IsCompletedSuccessfully) gain = Loudness.YouTubeNormalizationGain(fetch.Result);
            else _ = ApplyLateNextLoudnessAsync(fetch, nextGen);
        }
        else gain = Loudness.NormalizationGain(FindTrack(row.Entry.TrackId)?.Loudness);

        if (nextGen == preparedNextGeneration) preparedNextLoudnessDb = gain;
        return Task.FromResult(Settings.AudioEffects.Normalize ? gain : 0);
    }

    private async Task ApplyLateNextLoudnessAsync(Task<double?> fetch, int nextGen)
    {
        double? loudnessDb;
        try { loudnessDb = await fetch; } catch { return; }
        double gain = Loudness.YouTubeNormalizationGain(loudnessDb);
        if (nextGen == preparedNextGeneration)
        {
            preparedNextLoudnessDb = gain;
            if (Settings.AudioEffects.Normalize) Engine.SetNextNormalizationGain(gain, nextGen);
        }
        else if (nextGen == selectionGeneration)
        {
            trackLoudnessDb = gain;
            if (Settings.AudioEffects.Normalize) Engine.SetNormalizationGain(gain);
        }
    }
}
