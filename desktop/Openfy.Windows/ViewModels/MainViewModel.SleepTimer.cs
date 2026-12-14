using System.ComponentModel;
using System.Diagnostics;
using Microsoft.UI.Dispatching;
using Openfy.Core;
using Openfy.Windows.Services;
using TimerRules = Openfy.Core.SleepTimer;

namespace Openfy.Windows.ViewModels;

public sealed partial class MainViewModel
{
    private DispatcherQueueTimer? sleepClock;
    private long? fadeStarted;
    private int fadeSelection;
    private double fadeVolume;
    private static long NowMillis => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();

    public SleepTimerState SleepTimer { get; private set; } = new SleepTimerState.Off();
    public int? SleepTimerMinutes { get; private set; }
    public string SleepTimerRemainingText => SleepTimer switch
    {
        SleepTimerState.At at => I18n.T("player.sleepTimerRemaining", ("time", TimerRules.FormatRemaining(at.Remaining(NowMillis)))),
        SleepTimerState.EndOfTrack => I18n.T("player.sleepTimerRemainingEndOfTrack"),
        _ => ""
    };

    private bool SuppressSleepTransitions => fadeStarted.HasValue || TimerRules.ShouldPauseInsteadOfAdvance(SleepTimer);
    private bool SleepDue => SuppressSleepTransitions || SleepTimer is SleepTimerState.At at && at.Remaining(NowMillis) == 0;

    public void SetSleepTimer(int minutes)
    {
        if (!TimerRules.Minutes.Contains(minutes)) throw new ArgumentOutOfRangeException(nameof(minutes));
        ChangeSleepTimer(new SleepTimerState.At(NowMillis + minutes * 60_000L), minutes);
    }

    public void SetSleepTimerEndOfTrack() => ChangeSleepTimer(new SleepTimerState.EndOfTrack());
    public void CancelSleepTimer() => ChangeSleepTimer(new SleepTimerState.Off());

    private void ChangeSleepTimer(SleepTimerState state, int? minutes = null)
    {
        if (sleepClock != null)
        {
            sleepClock.Stop();
            sleepClock.Tick -= SleepTick;
            sleepClock = null;
        }
        if (fadeStarted.HasValue)
        {
            PropertyChanged -= OnSleepPlaybackChanged;
            fadeStarted = null;
            // A user volume change wins. The ramp never writes to the bound property.
            if (!disposed) Engine.SetVolume(Volume);
        }
        SleepTimer = state;
        SleepTimerMinutes = minutes;
        if (disposed) return;
        if (state is SleepTimerState.At)
        {
            sleepClock = DispatcherQueue.GetForCurrentThread().CreateTimer();
            sleepClock.Interval = TimeSpan.FromSeconds(1);
            sleepClock.Tick += SleepTick;
            sleepClock.Start();
        }
        else if (state is SleepTimerState.EndOfTrack)
        {
            CancelSleepTransition();
        }
        Notify(nameof(SleepTimer));
        Notify(nameof(SleepTimerRemainingText));
    }

    private void CancelSleepTransition()
    {
        Engine.CancelTransition();
        InvalidatePreparedNext();
    }

    private void OnSleepPlaybackChanged(object? sender, PropertyChangedEventArgs args)
    {
        if (args.PropertyName == nameof(Volume) || selectionGeneration != fadeSelection ||
            (args.PropertyName == nameof(Playing) && !Playing && !TimerRules.ShouldKeepFadeWhenStopped(Engine.CapturePresence().State)))
            CancelSleepTimer();
    }

    private void SleepTick(DispatcherQueueTimer clock, object args)
    {
        if (clock != sleepClock || SleepTimer is not SleepTimerState.At at) return;
        if (disposed) { CancelSleepTimer(); return; }
        if (!fadeStarted.HasValue)
        {
            Notify(nameof(SleepTimerRemainingText));
            if (at.Remaining(NowMillis) > 0) return;
            fadeStarted = Stopwatch.GetTimestamp();
            CancelSleepTransition();
            fadeSelection = selectionGeneration;
            fadeVolume = Engine.Volume;
            PropertyChanged += OnSleepPlaybackChanged;
            clock.Interval = TimeSpan.FromMilliseconds(50);
        }

        if (fadeSelection != selectionGeneration || !Playing)
        {
            if (fadeSelection == selectionGeneration)
            {
                if (TimerRules.ShouldKeepFadeWhenStopped(Engine.CapturePresence().State)) return;
                if (playbackLoading) _ = RunAsync(ToggleAsync);
            }
            CancelSleepTimer();
            return;
        }
        double elapsed = Stopwatch.GetElapsedTime(fadeStarted.Value).TotalMilliseconds;
        Engine.SetVolume(TimerRules.FadeGain(elapsed, TimerRules.FadeDurationMs, fadeVolume));
        if (elapsed < TimerRules.FadeDurationMs) return;
        try { Engine.Pause(); }
        finally { CancelSleepTimer(); }
        _ = RunAsync(PersistAsync);
    }
}
