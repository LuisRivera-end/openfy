using System.Text.Json;

namespace Openfy.Core;

/// <summary>The local scene surface can control only its current song. It never receives a path or an API token.</summary>
public static class SceneStudio
{
    public const string Host = "scenes.openfy.local";
    public const int ClockHz = 30;
    public static string Entry(bool settings) => $"https://{Host}/index.html" + (settings ? "?settings" : "?stage");

    public sealed record Command(string Type, string? Id = null, double Seconds = 0, double Height = 0, bool Open = false);
    public static Command? ReadCommand(string source, bool settings, string json, string? current, double duration)
    {
        if (source != Entry(settings) || json.Length > 2048) return null;
        Command? command;
        try { command = JsonSerializer.Deserialize<Command>(json, Contracts.Json); }
        catch (JsonException) { return null; }
        return command?.Type switch
        {
            "ready" or "painted" or "failed" => command,
            "size" when settings && command.Height is >= 80 and <= 4096 => command,
            "activity" or "menu" or "escape" or "toggle" when !settings => command,
            "favorite" when !settings && current != null && command.Id == current => command,
            "seek" when !settings && current != null && command.Id == current &&
                command.Seconds >= 0 && command.Seconds <= duration => command,
            _ => null,
        };
    }

    public sealed record Sample(double Position, double Duration, bool Playing, float Bass, float Mid, float High)
    {
        public string Type => "clock";
    }

    public static Sample Clock(double position, double duration, bool playing, AudioAnalysis? frame)
    {
        static float Band(float? value) => value is float level && float.IsFinite(level) ? Math.Clamp(level, 0, 1) : 0;
        if (!playing) frame = null;
        return new(Math.Max(0, double.IsFinite(position) ? position : 0), Math.Max(0, double.IsFinite(duration) ? duration : 0),
            playing, Band(frame?.Bass), Band(frame?.Mid), Band(frame?.High));
    }
}
