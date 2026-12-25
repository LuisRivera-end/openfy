using System.Net.Http;
using System.Text.Json;

namespace Openfy.Core;

public enum AlertSeverity { Error, Warning, Success, Info }
public enum AlertAction { Retry, Refresh, None }
public enum AlertReason
{
    Offline, Timeout, PcUnavailable, Unavailable, Restricted, SignIn, HumanCheck, RateLimited, Server,
    NoSpace, Permission, InvalidFile, DamagedCopy, Conflict, Expired, InUse, Unknown,
}

/// <summary>Technical detail of a failure. It is only classified, never shown.</summary>
public sealed record AlertFailure(string? Cause = null, string? Code = null, int? Status = null, string? Availability = null, string? AccessReason = null);

/// <summary>The local backend did not answer: Openfy is starting or recovering it.</summary>
public sealed class LibraryUnavailableException(string message) : IOException(message);

/// <summary>A failure whose reason is already known where it is thrown.</summary>
public sealed class AlertException(AlertReason reason, string message, Exception? inner = null) : IOException(message, inner)
{
    public AlertReason Reason { get; } = reason;
}

/// <summary>
/// Explains a failure without technical detail. Twin of alerts.ts, Alerts.kt and Alerts.swift, pinned by
/// tests/fixtures/alerts-contract.json. Texts live in alerts.* of the shared locales.
/// </summary>
public static class Alerts
{
    public static readonly string[] Operations = ["action", "play", "load", "search", "suggestions", "lyrics", "download", "storage", "import", "favorite",
        "saveAlbum", "addToPlaylist", "createPlaylist", "updatePlaylist", "deletePlaylist", "deleteSong", "sync", "update"];

    public static AlertReason Classify(AlertFailure failure)
    {
        var (cause, code, status, availability, accessReason) = failure;
        switch (cause)
        {
            case "offline": return AlertReason.Offline;
            case "timeout": return AlertReason.Timeout;
            case "pcUnavailable": return AlertReason.PcUnavailable;
            case "noSpace": return AlertReason.NoSpace;
            case "permission": return AlertReason.Permission;
            case "invalidFile": return AlertReason.InvalidFile;
            case "damagedCopy": return AlertReason.DamagedCopy;
            case "unavailable": return AlertReason.Unavailable;
        }
        switch (code)
        {
            case "NO_SPACE": return AlertReason.NoSpace;
            case "INVALID_ID" or "UNSUPPORTED_FORMAT" or "NOT_FOUND": return AlertReason.Unavailable;
            case "SEARCH_EXPIRED" or "INVALID_CURSOR": return AlertReason.Expired;
            case "ASSET_IN_USE": return AlertReason.InUse;
            case "AUDIO_UNAVAILABLE" or "STREAM_REJECTED" or "PROVIDER_UNAVAILABLE": return AlertReason.Server;
            case "UNAVAILABLE" or "LOGIN_REQUIRED" or "HUMAN_CHECK":
                if (accessReason == "HUMAN_CHECK" || code == "HUMAN_CHECK") return AlertReason.HumanCheck;
                if (accessReason == "SIGN_IN") return AlertReason.SignIn;
                if (accessReason is "AGE_CHECK" or "PRIVATE" or "MEMBERS_ONLY" || availability == "AGE_CHECK_REQUIRED") return AlertReason.Restricted;
                return availability == "LOGIN_REQUIRED" || code == "LOGIN_REQUIRED" ? AlertReason.SignIn : AlertReason.Unavailable;
        }
        return status switch
        {
            401 or 403 => AlertReason.Permission,
            404 => AlertReason.Unavailable,
            408 or 504 => AlertReason.Timeout,
            409 => AlertReason.Conflict,
            410 => AlertReason.Expired,
            413 or 415 => AlertReason.InvalidFile,
            429 => AlertReason.RateLimited,
            507 => AlertReason.NoSpace,
            >= 500 and <= 599 => AlertReason.Server,
            _ => AlertReason.Unknown,
        };
    }

    public static AlertSeverity Severity(AlertReason reason) => reason is AlertReason.Unavailable or AlertReason.Restricted or AlertReason.Server
        or AlertReason.NoSpace or AlertReason.Permission or AlertReason.InvalidFile or AlertReason.DamagedCopy or AlertReason.Unknown
        ? AlertSeverity.Error : AlertSeverity.Warning;

    public static AlertAction Action(AlertReason reason) => reason switch
    {
        AlertReason.Timeout or AlertReason.PcUnavailable or AlertReason.Server or AlertReason.InUse or AlertReason.Unknown => AlertAction.Retry,
        AlertReason.Expired => AlertAction.Refresh,
        _ => AlertAction.None,
    };

    /// <summary>Milliseconds on screen; null stays until it is used, dismissed or replaced.</summary>
    public static int? Duration(AlertSeverity severity, bool hasAction) =>
        hasAction ? null : severity is AlertSeverity.Success or AlertSeverity.Info ? 4000 : 8000;

    /// <summary>Whether a song that stopped with an error offers Retry.</summary>
    public static bool PlaybackRetry(RecoveryAction? recovery, bool online) =>
        recovery is not (RecoveryAction.Skip or RecoveryAction.Retry) && (recovery != RecoveryAction.Offline || online);

    /// <summary>The backend runs on this PC, so "your PC is not responding" would confuse: the text names the library.</summary>
    public static string ReasonKey(AlertReason reason) => "alerts.reasons." + (reason == AlertReason.PcUnavailable ? "libraryUnavailable" : JsonNamingPolicy.CamelCase.ConvertName(reason.ToString()));

    private const int DiskFull = unchecked((int)0x80070070), HandleDiskFull = unchecked((int)0x80070027);

    public static AlertReason From(Exception error)
    {
        if (error is AlertException known) return known.Reason;
        if (error is HttpRequestException { StatusCode: { } status })
            return Classify(new(null, error.Data["Code"] as string, (int)status, error.Data["Availability"] as string, error.Data["AccessReason"] as string));
        return Classify(new(error switch
        {
            LibraryUnavailableException or HttpRequestException => "pcUnavailable",
            OperationCanceledException or TimeoutException => "timeout",
            { HResult: DiskFull or HandleDiskFull } => "noSpace",
            UnauthorizedAccessException => "permission",
            FileNotFoundException or DirectoryNotFoundException => "unavailable",
            InvalidDataException => "invalidFile",
            _ => null,
        }));
    }

    /// <summary>What the user was doing, from the local request that failed.</summary>
    public static string OperationFor(string method, string path)
    {
        bool get = method == "GET";
        if (path.StartsWith("api/music/search", StringComparison.Ordinal)) return "search";
        if (path.StartsWith("api/music/recommendations", StringComparison.Ordinal)) return "suggestions";
        if (path.StartsWith("api/lyrics", StringComparison.Ordinal)) return "lyrics";
        if (path.StartsWith("api/sync", StringComparison.Ordinal)) return "sync";
        if (get) return "load";
        if (path.StartsWith("api/music/downloads", StringComparison.Ordinal)) return method == "POST" ? "download" : "action";
        if (path.StartsWith("api/music/saved-albums", StringComparison.Ordinal)) return "saveAlbum";
        if (path.StartsWith("api/music/saved", StringComparison.Ordinal) || path.EndsWith("/favorite", StringComparison.Ordinal)) return "favorite";
        if (path.StartsWith("api/playlists", StringComparison.Ordinal)) return method switch { "POST" => "createPlaylist", "DELETE" => "deletePlaylist", _ => "updatePlaylist" };
        return path.StartsWith("api/tracks/", StringComparison.Ordinal) && method == "DELETE" ? "deleteSong" : "action";
    }

    /// <summary>Marks what failed; the innermost mark wins unless <paramref name="replace"/>.</summary>
    public static void Mark(Exception error, string operation, bool replace = false)
    {
        if (replace || error.Data["Operation"] == null) error.Data["Operation"] = operation;
    }
    public static string OperationOf(Exception error) => error.Data["Operation"] as string ?? "action";
}
