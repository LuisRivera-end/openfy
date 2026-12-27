namespace Openfy.Core;

/// <summary>Placement rules for songs the user adds to the playback queue.</summary>
public static class QueueInsertion
{
    public const string End = "end";
    public const string Next = "next";

    public static string Normalize(string? value) => value == Next ? Next : End;

    /// <summary>
    /// Index where a manually added song is inserted. "next" goes right after the current item and after songs
    /// previously added the same way, so several additions play in the order added; anything else, or an invalid
    /// current index, appends at the end.
    /// </summary>
    public static int Index(string? position, int currentIndex, int count, Func<int, bool> isManual)
    {
        if (Normalize(position) != Next || currentIndex < 0 || currentIndex >= count) return count;
        var at = currentIndex + 1;
        while (at < count && isManual(at)) at++;
        return at;
    }

    // Resolve placement once, before any new entries can affect the manual run.
    public static (int Start, bool Manual) Block(string? position, int currentIndex, int count, Func<int, bool> isManual)
        => (Index(position, currentIndex, count, isManual), position == Next);
}
