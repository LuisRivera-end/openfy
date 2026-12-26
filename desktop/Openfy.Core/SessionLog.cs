using System.Text.Json;
using System.Text.RegularExpressions;

namespace Openfy.Core;

public static class SessionLog
{
    private static readonly object Gate = new();
    public static string? DirectoryPath { get; private set; }
    public static string SessionId { get; private set; } = "";
    public static void Begin(string directory)
    {
        lock (Gate)
        {
            DirectoryPath = null;
            try {
                Directory.CreateDirectory(directory);
                Rotate(directory);
                DirectoryPath = directory; SessionId = Guid.NewGuid().ToString("N");
            } catch { /* Diagnostics must never prevent startup. */ }
        }
        Write("session", "started", SessionId);
    }
    /// <summary>Starts empty files and keeps the last session: a report is usually written after reopening the app.</summary>
    public static void Rotate(string directory)
    {
        foreach (string name in new[] { "native", "backend" })
        {
            var current = Path.Combine(directory, name + ".jsonl");
            try { if (File.Exists(current)) File.Move(current, Path.Combine(directory, name + ".previous.jsonl"), true); }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException) { /* The new session matters more than the old one. */ }
            File.WriteAllText(current, "");
        }
    }
    public static string Clean(string value) => Regex.Replace(value, @"https?://[^\s""<>]+", match => {
        return Uri.TryCreate(match.Value, UriKind.Absolute, out var uri) ? uri.GetComponents(UriComponents.SchemeAndServer | UriComponents.Path, UriFormat.UriEscaped) : "[url]";
    });
    public static void Write(string operation, string outcome, string? target = null, double? elapsedMs = null, int? status = null, Exception? error = null, object? detail = null)
    {
        lock (Gate)
        {
            if (DirectoryPath == null) return;
            try {
                var entry = new { at = DateTimeOffset.UtcNow, session = SessionId, operation, outcome,
                    target = target == null ? null : Clean(target), elapsedMs,
                    status = status ?? (error is HttpRequestException { StatusCode: { } code } ? (int?)code : null),
                    errorType = error?.GetType().Name, error = error == null ? null : Clean(error.Message),
                    detail = detail == null ? (JsonElement?)null : JsonSerializer.Deserialize<JsonElement>(Clean(JsonSerializer.Serialize(detail, Contracts.Json))) };
                File.AppendAllText(Path.Combine(DirectoryPath, "native.jsonl"), JsonSerializer.Serialize(entry, Contracts.Json) + Environment.NewLine);
            } catch { /* Keep the original operation working if the disk is unavailable. */ }
        }
    }
}
