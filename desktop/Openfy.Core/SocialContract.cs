namespace Openfy.Core;

/// The WebView only sees the transferable catalog. Source paths, audio and other app state stay native.
public static class SocialContract
{
    public const string Host = "friends.openfy.invalid";
    public const string Page = "https://" + Host + "/index.html";
    public static readonly Guid Service = Guid.Parse("e8c70319-bc3b-458c-bfc8-1d580e7ffa14");
    public static readonly Guid Characteristic = Guid.Parse("f56f102a-de51-4d88-9746-3b2fba8729f0");
    public const int DrawerWidth = 408;
    public const int ClipSeconds = 30;
    public const int ProgressMs = 125;
    public static bool ValidCue(int seconds) => seconds is >= 0 and <= (86400 - ClipSeconds);
    public static bool Video(string? video) => video is { Length: 11 } &&
        video.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_');
    public static Uri? Cover(YouTubeSong? song)
    {
        if (!Valid(song)) return null;
        if (Uri.TryCreate(song!.Artwork, UriKind.Absolute, out var uri) && uri.Scheme == "https" &&
            uri.UserInfo == "" && uri.IsDefaultPort && new[] { ".ytimg.com", ".googleusercontent.com", ".ggpht.com" }
                .Any(suffix => uri.Host.EndsWith(suffix, StringComparison.OrdinalIgnoreCase)))
            return uri;
        return new Uri($"https://i.ytimg.com/vi/{song.VideoId}/hqdefault.jpg");
    }
    public const int TokenLength = 16;
    public static byte[]? Beacon(string? value) => Id(value) ? Convert.FromHexString(value!) : null;
    public static string? Peer(ReadOnlySpan<byte> bytes, string current)
    {
        if (bytes.Length != TokenLength || !Id(current)) return null;
        var token = Convert.ToHexStringLower(bytes);
        return token != current ? token : null;
    }
    public static bool Id(string? token) => token is { Length: 32 } && token.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f');
    public static bool Invite(string value) => value.StartsWith("openfy-social:v1:", StringComparison.Ordinal) &&
        Id(value["openfy-social:v1:".Length..]);
    public static bool Link(string? value) =>
        (value?.StartsWith("openfy-social://profile/", StringComparison.Ordinal) == true && Id(value["openfy-social://profile/".Length..])) ||
        (value?.StartsWith("openfy-social://playlist/", StringComparison.Ordinal) == true && Id(value["openfy-social://playlist/".Length..]));
    public static bool Google(string url) => Uri.TryCreate(url, UriKind.Absolute, out var address) &&
        address.Scheme == "https" && address.Host == "accounts.google.com" && address.UserInfo == "" &&
        address.IsDefaultPort && address.AbsolutePath == "/o/oauth2/v2/auth" && address.Query.Length > 1;
    public static bool Valid(YouTubeSong? song) =>
        song?.VideoId is { Length: 11 } && song.VideoId.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_') &&
        !string.IsNullOrWhiteSpace(song.Title) && song.Title.Length <= 300 && song.Artists != null && song.Duration is null or >= 0 and <= 86400;
    public static YouTubeSong? Playback(PlaybackEntry? item) =>
        item is { Source: "youtube" } && Valid(item.Song) ? item.Song : null;

    public static LibraryBackup Filter(LibraryBackup library)
    {
        var songs = library.Songs.Where(Valid).DistinctBy(s => s.VideoId).ToArray();
        var ids = songs.Select(s => "youtube:" + s.VideoId).ToHashSet(StringComparer.Ordinal);
        var favorites = library.Favorites.Where(ids.Contains).Distinct().ToArray();
        var lists = new List<BackupPlaylist>();
        foreach (var row in library.Playlists)
        {
            if (!Guid.TryParseExact(row.Id, "D", out _) || string.IsNullOrWhiteSpace(row.Name) || row.Name.Length > 100) continue;
            var entries = row.TrackIds.Where(ids.Contains).Distinct().ToList();
            if (entries.Count > 0 || row.TrackIds.Count == 0) lists.Add(row with { TrackIds = entries });
        }
        var albums = library.SavedAlbums?.Select(a => a with { Songs = a.Songs.Where(Valid).ToArray() })
            .Where(a => a.Songs.Length > 0).ToArray();
        var used = favorites.Concat(lists.SelectMany(p => p.TrackIds)).ToHashSet();
        return new(favorites, lists.ToArray(), songs.Where(s => used.Contains("youtube:" + s.VideoId)).ToArray(), albums);
    }

    public static bool DiscordAllowed(bool preference, bool signed, bool privateSession, bool enabled, long expires, long now, string? source) =>
        preference && source != "local" && (!signed || (!privateSession && enabled && expires > now));
}

/// <summary>Switching a session back to public never replays the current private selection.</summary>
public sealed class SocialSelection
{
    private string? key;
    private bool hidden;
    private long epoch;
    public bool Withheld { get; private set; }

    public void Privacy(bool active, long currentEpoch = 0)
    {
        hidden = active;
        // A private session can start and end between two successful lease renewals.
        var changed = epoch > 0 && currentEpoch > 0 && epoch != currentEpoch;
        if ((active || changed) && key != null) Withheld = true;
        if (currentEpoch > 0) epoch = currentEpoch;
    }

    public void Select(string track, string? queueId)
    {
        var next = track + "/" + queueId;
        if (key == next) return;
        key = next;
        Withheld = hidden;
    }
}
