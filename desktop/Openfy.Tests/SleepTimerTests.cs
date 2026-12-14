using Openfy.Core;
using Xunit;

public sealed class SleepTimerTests
{
    [Fact]
    public void OffersThePlayerPresetsInOrder() =>
        Assert.Equal(new[] { 5, 15, 30, 45, 60 }, SleepTimer.Minutes);

    [Fact]
    public void RecomputesFromTheDeadlineAfterSuspensionOrClockChanges()
    {
        var timer = new SleepTimerState.At(300_000);
        Assert.Equal(299_000, timer.Remaining(1000));
        Assert.Equal(0, timer.Remaining(360_000));
        Assert.Equal(100, timer.Remaining(299_900));
        Assert.Equal(0, timer.Remaining(300_000));
    }

    [Theory]
    [InlineData(-1, "0:00")]
    [InlineData(1, "0:01")]
    [InlineData(60_000, "1:00")]
    [InlineData(305_000, "5:05")]
    [InlineData(3_599_000, "59:59")]
    [InlineData(3_600_000, "1:00:00")]
    [InlineData(3_723_000, "1:02:03")]
    public void FormatsTheCountdown(long ms, string expected) =>
        Assert.Equal(expected, SleepTimer.FormatRemaining(ms));

    [Theory]
    [InlineData(-50, .8)]
    [InlineData(0, .8)]
    [InlineData(750, .6)]
    [InlineData(1500, .4)]
    [InlineData(3000, 0)]
    [InlineData(3300, 0)]
    public void FadesLinearlyFromTheCurrentLevel(int elapsed, double expected) =>
        Assert.Equal(expected, SleepTimer.FadeGain(elapsed, SleepTimer.FadeDurationMs, .8), 8);

    [Fact]
    public void ClampsGainAndHandlesInstantFade()
    {
        Assert.Equal(0, SleepTimer.FadeGain(0, 0, .8));
        Assert.Equal(0, SleepTimer.FadeGain(0, 100, -1));
        Assert.Equal(1, SleepTimer.FadeGain(0, 100, 2));
    }

    [Theory]
    [InlineData(PlaybackPresenceState.Playing, true)]
    [InlineData(PlaybackPresenceState.Buffering, true)]
    [InlineData(PlaybackPresenceState.Ended, true)]
    [InlineData(PlaybackPresenceState.Paused, false)]
    [InlineData(PlaybackPresenceState.Loading, false)]
    [InlineData(PlaybackPresenceState.Idle, false)]
    [InlineData(PlaybackPresenceState.Failed, false)]
    public void KeepsFadeAcrossNaturalEndUntilAutomaticAdvance(PlaybackPresenceState state, bool expected) =>
        Assert.Equal(expected, SleepTimer.ShouldKeepFadeWhenStopped(state));

    [Fact]
    public void OnlyEndOfTrackInterceptsNaturalAdvance()
    {
        Assert.False(SleepTimer.ShouldPauseInsteadOfAdvance(new SleepTimerState.Off()));
        Assert.False(SleepTimer.ShouldPauseInsteadOfAdvance(new SleepTimerState.At(0)));
        Assert.True(SleepTimer.ShouldPauseInsteadOfAdvance(new SleepTimerState.EndOfTrack()));
    }
}
