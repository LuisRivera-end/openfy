using System.Text.Json;
using Openfy.Core;
using Xunit;

namespace Openfy.Tests;

public class SavedAlbumsTests
{
    private static JsonElement Contract()
    {
        using var file = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "saved-albums-contract.json")));
        return file.RootElement.Clone();
    }

    [Fact]
    public void GroupsMatchTheSharedContract()
    {
        foreach (var test in Contract().GetProperty("groups").EnumerateArray())
        {
            var entries = test.GetProperty("songs").EnumerateArray().Select(song => song.GetProperty("source").GetString() == "local"
                ? new PlaybackEntry("local", "local-track")
                : new PlaybackEntry("youtube", Song: new(song.GetProperty("videoId").GetString()!, "", [], null, null, null, AlbumId: song.GetProperty("albumId").GetString())));
            var videoIds = test.GetProperty("videoIds").EnumerateArray().Select(id => id.GetString()!).ToHashSet();
            Assert.True(test.GetProperty("covered").GetBoolean() == SavedAlbums.CoversGroup(test.GetProperty("album").GetString()!, videoIds, entries),
                test.GetProperty("name").GetString());
        }
    }

    [Fact]
    public void OrderMatchesTheSharedContract()
    {
        var order = Contract().GetProperty("order");
        var albums = order.GetProperty("albums").EnumerateArray().Select(album => new SavedAlbum(album.GetProperty("id").GetString()!, "", [], null, null, [], album.GetProperty("savedAt").GetInt64()));
        Assert.Equal(order.GetProperty("expected").EnumerateArray().Select(id => id.GetString()!), SavedAlbums.NewestFirst(albums).Select(album => album.Id));
    }

    [Fact]
    public void LibraryAndBackupKeepSavedAlbums()
    {
        var album = Contract().GetProperty("wire").Deserialize<SavedAlbum>(Contracts.Json)!;
        Assert.Equal(2, album.Songs.Length);
        var library = JsonSerializer.Deserialize<Library>(JsonSerializer.Serialize(new Library([], [], [], [album]), Contracts.Json), Contracts.Json)!;
        Assert.Equal(album.Id, Assert.Single(library.SavedAlbums!).Id);
        Assert.Equal(album.Id, Assert.Single(LibraryBackup.From(library).SavedAlbums!).Id);
        Assert.DoesNotContain("savedAlbums", JsonSerializer.Serialize(LibraryBackup.From(new([], [])), Contracts.Json));
    }
}
