using Openfy.Core;
using Openfy.Windows.Services;

namespace Openfy.Windows.ViewModels;

/// <summary>The one alert on screen. <see cref="Error"/> keeps its text; a newer alert replaces it.</summary>
public sealed partial class MainViewModel
{
    private sealed record AlertState(AlertSeverity Severity, bool Playback, Func<Task>? Retry, bool Refresh);
    private AlertState? errorAlert;
    public AlertSeverity ErrorSeverity => errorAlert?.Severity ?? AlertSeverity.Error;
    /// <summary>Tells why the current song stopped, so it stays while that is true.</summary>
    public bool ErrorIsPlayback => errorAlert?.Playback == true;
    public bool CanRetryError => Error.Length > 0 && errorAlert is { } alert
        && (alert.Playback ? !playbackLoading && Alerts.PlaybackRetry(RecoveryNotice?.Action, StreamReachable) : alert.Retry != null);
    public string RetryLabel => I18n.T(errorAlert?.Refresh == true ? "common.refresh" : "common.retry");

    public void ShowAlert(AlertSeverity severity, string text) => Show(text, new(severity, false, null, false));
    private void ShowPlaybackError(string text, AlertSeverity severity = AlertSeverity.Error) => Show(text, new(severity, true, null, false));
    private void Show(string text, AlertState state) { errorAlert = state; Error = text; }

    private void ShowFailure(Exception failure, Func<Task> retry)
    {
        // Some actions already throw one of our own texts.
        if (failure is InvalidOperationException && I18n.IsText(failure.Message)) { ShowAlert(AlertSeverity.Error, failure.Message); return; }
        string operation = Alerts.OperationOf(failure);
        // Repeating "next song" would skip another one: a song that did not open retries itself.
        if (operation == "play") { ShowPlaybackError(I18n.Explain(failure)); return; }
        var reason = Alerts.From(failure);
        if (reason == AlertReason.Server && !InternetAvailable) reason = AlertReason.Offline;
        var action = Alerts.Action(reason);
        Show(I18n.Explain(operation, reason), new(Alerts.Severity(reason), false, action == AlertAction.None ? null : retry, action == AlertAction.Refresh));
    }

    public Task RetryErrorAsync() => errorAlert is { Playback: false, Retry: { } retry } ? retry() : RunAsync(ToggleAsync);

    public void DismissError()
    {
        if (playbackLoading && RecoveryNotice != null) { Error = ""; return; }
        ClearRecovery();
    }
}
