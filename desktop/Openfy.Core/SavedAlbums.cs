namespace Openfy.Core;

/// <summary>Library rule shared with the other clients via tests/fixtures/saved-albums-contract.json. The server owns stamps and merges.</summary>
public static class SavedAlbums
{
    /// <summary>A library group is the same album when every one of its songs belongs to the saved one.</summary>
    public static bool CoversGroup(string albumId, IReadOnlySet<string> videoIds, IEnumerable<PlaybackEntry> entries)
    {
        bool any = false;
        foreach (var entry in entries)
        {
            if (entry.Source != "youtube" || entry.Song is not { } song || song.AlbumId != albumId && !videoIds.Contains(song.VideoId)) return false;
            any = true;
        }
        return any;
    }

    public static IEnumerable<SavedAlbum> NewestFirst(IEnumerable<SavedAlbum> albums)
        => albums.OrderByDescending(album => album.SavedAt).ThenBy(album => album.Id, StringComparer.Ordinal);
}
