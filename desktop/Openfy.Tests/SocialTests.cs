using System.Text.Json;
using Openfy.Core;
using Xunit;

namespace Openfy.Tests;

public class SocialTests
{
    [Fact]
    public void LeavingPrivateModeDoesNotSendTheCurrentTrackToDiscord()
    {
        var selection = new SocialSelection();
        selection.Select("youtube:visible", "entry-1");
        Assert.False(selection.Withheld);
        selection.Privacy(true);
        Assert.True(selection.Withheld);
        selection.Select("youtube:private", "entry-2");
        selection.Privacy(false);
        selection.Select("youtube:private", "entry-2");
        Assert.True(selection.Withheld);
        selection.Privacy(false);
        Assert.True(selection.Withheld);
        selection.Select("youtube:private", "entry-3");
        Assert.False(selection.Withheld);
    }

    [Fact]
    public void DiscordHoldsASelectionWhenAnEntirePrivateSessionPassedBetweenPolls()
    {
        var selection = new SocialSelection();
        selection.Privacy(false, 4);
        selection.Select("youtube:private", "entry-1");
        selection.Privacy(false, 6);
        selection.Select("youtube:private", "entry-1");
        Assert.True(selection.Withheld);
        selection.Privacy(false, 6);
        Assert.True(selection.Withheld);
        selection.Select("youtube:public", "entry-2");
        Assert.False(selection.Withheld);
    }

    [Fact]
    public void BluetoothCarriesOnlyTheEphemeralTokenInWireOrder()
    {
        var sample = JsonSerializer.Deserialize<JsonElement>(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "social-contract.json")));
        var ble = sample.GetProperty("bluetooth");
        Assert.Equal(Guid.Parse(ble.GetProperty("service").GetString()!), SocialContract.Service);
        Assert.Equal(Guid.Parse(ble.GetProperty("value").GetString()!), SocialContract.Characteristic);
        Assert.Equal(SocialContract.TokenLength, ble.GetProperty("bytes").GetInt32());
        const string current = "abababababababababababababababab";
        const string peer = "000102030405060708090a0b0c0d0e0f";
        var raw = Enumerable.Range(0, 16).Select(x => (byte)x).ToArray();
        Assert.Equal(raw, SocialContract.Beacon(peer));
        Assert.Equal(peer, SocialContract.Peer(raw, current));
        Assert.Null(SocialContract.Peer(raw, peer));
        Assert.Null(SocialContract.Peer(raw, ""));
        Assert.Null(SocialContract.Peer(raw.AsSpan(1), current));
        Assert.Null(SocialContract.Beacon(peer.ToUpperInvariant()));
        Assert.Null(SocialContract.Beacon("openfy-social:v1:" + peer));
        Assert.Null(SocialContract.Beacon(null));
    }

    [Fact]
    public async Task OnlyTypedLinksReachAnAlreadyRunningPlayer()
    {
        const string link = "openfy-social://profile/0123456789abcdef0123456789abcdef";
        Assert.Equal(link, SocialActivation.Parse(["Openfy.exe", "--open-social", link]));
        Assert.Null(SocialActivation.Parse(["--open-social", link, "--shutdown"]));
        string pipe = "Openfy.Social.Test." + Guid.NewGuid().ToString("N");
        using var stop = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        var received = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
        var listening = SocialActivation.ListenAsync(pipe, value => received.TrySetResult(value), stop.Token);
        try
        {
            Assert.False(await SocialActivation.SendAsync(pipe, "openfy-social:v1:0123456789abcdef0123456789abcdef"));
            Assert.True(await SocialActivation.SendAsync(pipe, link));
            Assert.Equal(link, await received.Task.WaitAsync(stop.Token));
        }
        finally { await stop.CancelAsync(); await listening; }
    }

    [Fact]
    public void InvitationsAndUntrustedCatalogRespectTheSameContract()
    {
        var sample = JsonSerializer.Deserialize<JsonElement>(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "social-contract.json")));
        Assert.True(SocialContract.Invite(sample.GetProperty("invite").GetString()!));
        var sharing = sample.GetProperty("sharing");
        foreach (var pair in sharing.GetProperty("examples").EnumerateArray()) {
            var reference = pair.GetProperty("reference").GetString()!;
            var native = pair.GetProperty("native").GetString()!;
            Assert.True(SocialContract.Link(native));
            Assert.Equal(reference, native.Replace("openfy-social://", "openfy-").Replace("/", ":v1:"));
            Assert.False(SocialContract.Link(sharing.GetProperty("origin").GetString() + "/open#" + reference));
        }
        foreach (var value in sample.GetProperty("links").EnumerateArray()) Assert.True(SocialContract.Link(value.GetString()));
        foreach (var value in sample.GetProperty("invalidLinks").EnumerateArray()) Assert.False(SocialContract.Link(value.GetString()));
        foreach (var value in sample.GetProperty("reject").EnumerateArray()) Assert.False(SocialContract.Invite(value.GetString()!));
        Assert.True(SocialContract.Google("https://accounts.google.com/o/oauth2/v2/auth?state=test"));
        Assert.False(SocialContract.Google("https://accounts.google.com.example.org/o/oauth2/v2/auth?state=test"));
        // Production LibraryBackup.From only contains remote metadata. Apply the same source check to the wire fixture.
        var raw = sample.GetProperty("library");
        var backup = raw.Deserialize<LibraryBackup>(Contracts.Json)!;
        var songs = raw.GetProperty("songs").EnumerateArray().Where(v => !v.TryGetProperty("source", out var source) ||
            source.GetString() == "youtube").Select(s => s.Deserialize<YouTubeSong>(Contracts.Json)!).ToArray();
        var filtered = SocialContract.Filter(backup with { Songs = songs });
        Assert.Equal(sample.GetProperty("expectedTrackIds").EnumerateArray().Select(x => x.GetString()), Assert.Single(filtered.Playlists).TrackIds);
        var cache = sample.GetProperty("playlistCache");
        Assert.Equal(cache.GetProperty("order").EnumerateArray().Select(x => "youtube:" + x.GetString()),
            Assert.Single(filtered.Playlists).TrackIds);
        Assert.Equal(0, cache.GetProperty("accessCheckMs").GetInt32());
        Assert.Equal(1, sample.GetProperty("events").GetProperty("protocol").GetInt32());
        Assert.Equal(3600000, sample.GetProperty("events").GetProperty("maxTrackMs").GetInt32());
        Assert.Equal(new[] { "classic", "glass", "clay", "minimal" }, sample.GetProperty("friendsPanel").GetProperty("styles").EnumerateArray().Select(item => item.GetString()));
        Assert.True(sample.GetProperty("friendsPanel").GetProperty("profilePalette").GetBoolean());
        var contrast = sample.GetProperty("friendsPanel").GetProperty("contrast");
        Assert.Equal(4.5, contrast.GetProperty("text").GetDouble());
        Assert.Equal(3, contrast.GetProperty("boundary").GetInt32());
        Assert.Equal("#000000", contrast.GetProperty("lightInk").GetString());
        Assert.Equal("#FFFFFF", contrast.GetProperty("darkInk").GetString());
        Assert.True(sample.GetProperty("friendsPanel").GetProperty("keepsPage").GetBoolean());
        Assert.Equal(SocialContract.DrawerWidth, sample.GetProperty("friendsPanel").GetProperty("width").GetInt32());
        var anthem = sample.GetProperty("profileSong");
        Assert.False(anthem.GetProperty("autoplay").GetBoolean());
        Assert.True(anthem.GetProperty("resumeOnRelease").GetBoolean());
        Assert.Equal(SocialContract.ProgressMs, anthem.GetProperty("progressMs").GetInt32());
        Assert.Equal(SocialContract.ClipSeconds, anthem.GetProperty("clipSeconds").GetInt32());
        int maxCue = anthem.GetProperty("maxCue").GetInt32();
        Assert.True(SocialContract.ValidCue(maxCue));
        Assert.False(SocialContract.ValidCue(maxCue + 1));
        Assert.False(SocialContract.ValidCue(-1));
        Assert.Equal(anthem.GetProperty("cover").GetString(), SocialContract.Cover(songs[0] with {
            Artwork = anthem.GetProperty("blocked").GetString()
        })?.AbsoluteUri);
        Assert.Equal(anthem.GetProperty("videoId").GetString(), songs[0].VideoId);
        Assert.True(SocialContract.Valid(songs[0]));
        Assert.Single(filtered.Favorites);
        Assert.Null(SocialContract.Playback(new PlaybackEntry("local", "PERSONAL", songs[0])));
        Assert.Equal(songs[0], SocialContract.Playback(new PlaybackEntry("youtube", Song: songs[0])));
    }

    [Fact]
    public void DiscordRequiresCurrentConsentAndNeverPublishesLocalTracks()
    {
        Assert.True(SocialContract.DiscordAllowed(true, false, false, false, 0, 2, "youtube"));
        Assert.False(SocialContract.DiscordAllowed(true, true, false, false, 0, 2, "youtube"));
        Assert.False(SocialContract.DiscordAllowed(true, true, true, true, 4, 2, "youtube"));
        Assert.False(SocialContract.DiscordAllowed(true, true, false, true, 2, 2, "youtube"));
        Assert.False(SocialContract.DiscordAllowed(false, true, false, true, 4, 2, "youtube"));
        Assert.False(SocialContract.DiscordAllowed(true, true, false, true, 4, 2, "local"));
        Assert.True(SocialContract.DiscordAllowed(true, true, false, true, 4, 2, "youtube"));
    }
}
