namespace Openfy.Core;

public static class ShareLink
{
    public static string? YouTubeMusicUrl(string? songId, string? source = null)
    {
        const string prefix = "youtube:";
        if (songId is null) return null;
        if (songId.StartsWith(prefix, StringComparison.Ordinal)) songId = songId[prefix.Length..];
        else if (source != "youtube") return null;
        return string.IsNullOrWhiteSpace(songId) ? null
            : "https://music.youtube.com/watch?v=" + Uri.EscapeDataString(songId);
    }
}
