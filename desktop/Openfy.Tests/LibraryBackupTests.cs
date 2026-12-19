using System.Text.Json;
using Openfy.Core;
using Xunit;

namespace Openfy.Tests;

public class LibraryBackupTests
{
    [Fact]
    public void IncludesFavoritesAndPlaylistSongsOutsideQueue()
    {
        using var file = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "library-backup.json")));
        var expected = file.RootElement.GetProperty("library").Deserialize<LibraryBackup>(Contracts.Json)!;
        var saved = expected.Songs.Select(song => new SavedYouTubeSong(song, expected.Favorites.Contains("youtube:" + song.VideoId), 0)).ToList();
        saved.Add(new(expected.Songs[0] with { VideoId = "unrelated01" }, false, 0));
        var lists = expected.Playlists.Select(p => new Playlist(p.Id, p.Name, p.TrackIds, 1, 0)).ToList();
        var actual = LibraryBackup.From(new Library([], lists, saved));
        Assert.Equal(JsonSerializer.Serialize(expected), JsonSerializer.Serialize(actual));
    }
}
