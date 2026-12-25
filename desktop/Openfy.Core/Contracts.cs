using System.Text.Json;
using System.Text.Json.Serialization;

namespace Openfy.Core;

public static class Contracts
{
    public const int Protocol = 1;
    public static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web) { WriteIndented = false };
}
public record TrackLoudness(double Integrated, double? TruePeak);
public sealed record TrackMixAnalysis(
    double Bpm,
    double BeatOffsetMs,
    string Camelot,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] double? IntroEndMs = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] double? OutroStartMs = null,
    long AnalyzedAt = 0,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] double? IntroPeakMs = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] double? OutroFadeStartMs = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] double? BpmConfidence = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] double? KeyConfidence = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] double? AudibleEndMs = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] double? IntroBpm = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] double? IntroDownbeatMs = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] double? IntroGridConfidence = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] double? OutroBpm = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] double? OutroDownbeatMs = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] double? OutroGridConfidence = null);
public record Asset(string Id, string Mime, long Bytes, string Hash, string Variant);
public record TrackInfo(string Id, string Title, string Artist, string AlbumArtist, string Album, string AlbumId,
    double Duration, int TrackNumber, int Disc, int? Year, string Format, string? Artwork, string[] Palette,
    Asset Original, Asset? Mobile, string Conversion, string? ConversionError, int ConversionProgress, bool Favorite, long AddedAt, [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string[]? Genres = null, [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] TrackLoudness? Loudness = null, [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] TrackMixAnalysis? MixAnalysis = null);
public record BackupPlaylist(string Id, string Name, List<string> TrackIds);
public record LibraryBackup(string[] Favorites, BackupPlaylist[] Playlists, YouTubeSong[] Songs,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] SavedAlbum[]? SavedAlbums = null)
{
    public static LibraryBackup From(Library library)
    {
        var favorites = library.Tracks.Where(t => t.Favorite).Select(t => t.Id)
            .Concat(library.SavedSongs.Where(s => s.Favorite).Select(s => "youtube:" + s.Song.VideoId)).ToArray();
        var ids = favorites.Concat(library.Playlists.SelectMany(p => p.TrackIds)).ToHashSet();
        return new(favorites, library.Playlists.Select(p => new BackupPlaylist(p.Id, p.Name, p.TrackIds)).ToArray(),
            library.SavedSongs.Where(s => ids.Contains("youtube:" + s.Song.VideoId)).Select(s => s.Song).ToArray(),
            library.SavedAlbums is { Count: > 0 } albums ? albums.ToArray() : null);
    }
}

public record Playlist(string Id, string Name, List<string> TrackIds, int Revision, long UpdatedAt);
public record StoredYouTubeAudio(Asset Asset, double Duration, string? Artwork, string[] Palette, long DownloadedAt);
public record SavedYouTubeSong(YouTubeSong Song, bool Favorite, long AddedAt, StoredYouTubeAudio? LocalAudio = null);
public record AudioDownloadJob(string Id, string VideoId, YouTubeSong Song, string State, long Bytes, long Total,
    int Attempts, string? Error, string? ErrorCode, bool Suppressed, long CreatedAt, long UpdatedAt);
public record OfflineCollection(string Key, string Kind, string Id, string Title, string? Artwork, List<PlaybackEntry> Entries, int? Revision, bool Enabled, long UpdatedAt);
public record Library(List<TrackInfo> Tracks, List<Playlist> Playlists, List<SavedYouTubeSong>? YouTubeSongs = null, List<SavedAlbum>? SavedAlbums = null)
{
    [JsonIgnore] public IEnumerable<SavedYouTubeSong> SavedSongs => YouTubeSongs ?? [];
    public StoredYouTubeAudio? AudioFor(PlaybackEntry entry) => entry.Source == "youtube" ? SavedSongs.FirstOrDefault(saved => saved.Song.VideoId == entry.Song?.VideoId)?.LocalAudio : null;
    public bool IsDownloaded(PlaybackEntry entry) => entry.Source == "local" ? Tracks.Any(track => track.Id == entry.TrackId) : AudioFor(entry) != null;
    public PlaybackEntry? EntryForId(string id) => id.StartsWith("youtube:", StringComparison.Ordinal)
        ? SavedSongs.FirstOrDefault(saved => "youtube:" + saved.Song.VideoId == id) is { } saved ? new("youtube", Song: saved.Song) : null
        : Tracks.Any(track => track.Id == id) ? new("local", id) : null;
    public bool IsFavorite(PlaybackEntry entry) => entry.Source == "youtube"
        ? SavedSongs.Any(saved => saved.Song.VideoId == entry.Song?.VideoId && saved.Favorite)
        : Tracks.Any(track => track.Id == entry.TrackId && track.Favorite);
}
public record ArtistRef(string? Id, string Name);
public record YouTubeSong(string VideoId, string Title, string[] Artists, string? Album, string? Artwork,
    double? Duration, [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] ArtistRef[]? ArtistRefs = null, string? AlbumId = null, [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string[]? Genres = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? VideoType = null);
public record YouTubeVideo(string VideoId, string Title, string[] Artists, string? Album, string? Artwork,
    double? Duration, [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] ArtistRef[]? ArtistRefs = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? AlbumId = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string[]? Genres = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? VideoType = null,
    string? Views = null)
{
    public YouTubeSong ToSong() => new(VideoId, Title, Artists, Album, Artwork, Duration, ArtistRefs, AlbumId, Genres, VideoType);
}
public record YouTubeArtist(string Id, string Name, string? Artwork);
public record YouTubeAlbum(string Id, string Title, ArtistRef[] Artists, string? Artwork, int? Year);
public record ArtistProfile(string Id, string Name, string? Artwork, string? Description, YouTubeSong[] TopSongs,
    YouTubeAlbum[] Albums, YouTubeAlbum[] Singles, Dictionary<string, bool> Expandable, string? Banner = null, YouTubeArtist[]? Similar = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] YouTubeVideo[]? Videos = null);
public record AlbumDetail(string Id, string Title, ArtistRef[] Artists, string? Artwork, int? Year, YouTubeSong[] Songs,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Description = null);
/// <summary>An album kept whole in the library without downloading its audio (shared/types/music.ts).</summary>
public record SavedAlbum(string Id, string Title, ArtistRef[] Artists, string? Artwork, int? Year, YouTubeSong[] Songs, long SavedAt);
public record SongPage(YouTubeSong[] Songs, string? NextCursor);
public record VideoPage(YouTubeVideo[] Videos, string? NextCursor);
public record ArtistPage(YouTubeArtist[] Artists, string? NextCursor);
public record ReleasePage(YouTubeAlbum[] Albums, string? NextCursor);
public record AlbumSearchPage(YouTubeAlbum[] Albums, string? NextCursor);
public record MusicVideoResult(string? VideoId, double? Duration, string? Kind);
public record PlaybackEntry(string Source, [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? TrackId = null, [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] YouTubeSong? Song = null, [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? QueueId = null, [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] ListeningContext? Context = null)
{
    [JsonIgnore]
    public string Key => Source == "local" ? TrackId ?? "" : "youtube:" + Song?.VideoId;
}
public record PlaybackSnapshot(int Version, List<PlaybackEntry> Queue, int Index, double Position, string Repeat, bool Shuffle, double Volume, [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] List<string>? OriginalOrder = null, [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? ShuffleMode = null)
{
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)]
    public bool RepeatShuffleMigrated { get; init; }
    public static PlaybackSnapshot Empty => new(2, [], 0, 0, "off", false, .75);
}
/// <summary>A timed fragment of a line; fragments concatenate to the line text (shared/types/lyrics.ts).</summary>
public record LyricsWord(double Time, string Text, [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] double? End = null);
/// <summary>Words exist only when the source carries real per-word timing; End is the source's explicit end of the last word.</summary>
public record LyricsLine(double Time, string Text, [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] LyricsWord[]? Words = null, [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] double? End = null);
public record LyricsSignature(string Title, string[] Artists, string? Album, double? Duration);
public record LyricsResult(string Key, LyricsSignature Signature, string Status, string? Source,
    string? Attribution, string? SourceUrl, long FetchedAt, long ExpiresAt, string PlainText, LyricsLine[] Lines,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] int? Format = null);
// Width and Height are physical pixels at Dpi; 0 marks placements saved before Dpi was recorded.
public record WindowPlacement(int X, int Y, int Width, int Height, string Monitor = "", int Dpi = 0);
public sealed class DesktopSettings
{
    public bool DiscordPresenceEnabled { get; set; } = true;
    public bool Effects { get; set; } = true;
    public bool Force24 { get; set; }
    public bool WidgetLocked { get; set; }
    public bool MiniVisible { get; set; }
    public bool WidgetVisible { get; set; }
    /// <summary>Mini and widget show the sung line of synchronized lyrics.</summary>
    public bool CompactLyrics { get; set; } = true;
    /// <summary>Mixup analyzes the next streaming song on metered connections too.</summary>
    public bool MixAnalyzeOnMetered { get; set; }
    /// <summary>The user allowed music videos on a metered connection.</summary>
    public bool VideoMeteredConsent { get; set; }
    /// <summary>Fullscreen replaces the cover with the album's looping video when it has one.</summary>
    public bool MotionArt { get; set; } = true;
    private string bigPictureStyle = "classic";
    /// <summary>Big Picture type ("classic" or "scenes", shared/utils/kinetic.ts); unknown or missing values mean classic.</summary>
    [JsonConverter(typeof(TransparencyValueConverter))]
    public string BigPictureStyle
    {
        get => bigPictureStyle;
        set => bigPictureStyle = Kinetic.BigPictureStyle(value);
    }
    private string mixLayout = "pair";
    /// <summary>Device-local Big Picture mix layout. Missing or unknown values use the side-by-side pair.</summary>
    [JsonConverter(typeof(TransparencyValueConverter))]
    public string MixLayout
    {
        get => mixLayout;
        set => mixLayout = MixScene.ArrangementKey(MixScene.ParseArrangement(value));
    }
    private string queuePosition = QueueInsertion.End;
    /// <summary>Where "Add to queue" places a song: "end" (default) or "next" (after the current song).</summary>
    [JsonConverter(typeof(TransparencyValueConverter))]
    public string QueuePosition
    {
        get => queuePosition;
        set => queuePosition = QueueInsertion.Normalize(value);
    }
    /// <summary>Screen transitions, control motion, and micro-interactions (respects OS animations setting).</summary>
    public bool MotionUi { get; set; } = true;
    private string transparency = "default";
    [JsonConverter(typeof(TransparencyValueConverter))]
    public string Transparency
    {
        get => transparency;
        set => transparency = value is "on" or "off" ? value : "default";
    }
    private string theme = Themes.ClassicId;
    /// <summary>Personalización theme id (shared/themes); unknown or missing values fall back to Clásico.</summary>
    [JsonConverter(typeof(TransparencyValueConverter))]
    public string Theme
    {
        get => theme;
        set => theme = Openfy.Core.ThemeColors.MigrateThemeId(value, "windows") is { } id && Themes.IsKnown(id) ? id : Themes.ClassicId;
    }
    private Dictionary<string, ColorChoice> themeColors = [];
    /// <summary>The colour each coloured style remembers ({"glass":{"preset":"blue"}}); invalid entries are dropped, missing styles use Lila.</summary>
    [JsonConverter(typeof(ThemeColorsConverter))]
    public Dictionary<string, ColorChoice> ThemeColors
    {
        get => themeColors;
        set => themeColors = Openfy.Core.ThemeColors.Normalize(value?.ToDictionary(p => p.Key, p => (ColorChoice?)p.Value));
    }
    private string themeMode = Themes.SystemMode;
    /// <summary>"system", "light" or "dark"; anything else means "system".</summary>
    [JsonConverter(typeof(TransparencyValueConverter))]
    public string ThemeMode
    {
        get => themeMode;
        set => themeMode = value is "light" or "dark" ? value : Themes.SystemMode;
    }
    private string language = Locales.SystemPreference;
    /// <summary>"system", "es-MX" or "en-US"; anything else means "system".</summary>
    [JsonConverter(typeof(TransparencyValueConverter))]
    public string Language
    {
        get => language;
        set => language = Locales.IsKnownPreference(value) ? value : Locales.SystemPreference;
    }
    private string logo = BrandingCatalog.AutoLogo;
    /// <summary>Personalización logo id ("auto", "custom", or shared/branding/logos.json id).</summary>
    [JsonConverter(typeof(TransparencyValueConverter))]
    public string Logo
    {
        get => logo;
        set => logo = BrandingCatalog.NormalizeLogoChoice(value);
    }
    private string font = BrandingCatalog.DefaultFont;
    /// <summary>Personalización font id (shared/fonts/catalog.json id, "system:...", or "custom:...").</summary>
    [JsonConverter(typeof(TransparencyValueConverter))]
    public string Font
    {
        get => font;
        set => font = BrandingCatalog.NormalizeWindowsFontChoice(value);
    }
    private AudioEffectsSettings audioEffects = new();
    /// <summary>Equalizer and loudness normalization of this device; invalid stored values fall back to defaults.</summary>
    public AudioEffectsSettings AudioEffects
    {
        get => audioEffects;
        set => audioEffects = Equalizer.Sanitize(value);
    }
    public Dictionary<string, WindowPlacement> Windows { get; set; } = [];
    public Dictionary<string, LibraryFilters> LibraryFilters { get; set; } = [];

    private sealed class TransparencyValueConverter : JsonConverter<string>
    {
        public override string Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
        {
            if (reader.TokenType == JsonTokenType.String) return reader.GetString()!;
            reader.Skip();
            return "default";
        }

        public override void Write(Utf8JsonWriter writer, string value, JsonSerializerOptions options)
            => writer.WriteStringValue(value);
    }
}
/// <summary>POST /api/motion/resolve: "ready", verified "none", or retryable "unmatched" (shared/types/music.ts).</summary>
public record MotionArtResult(string Status, string? Url = null, int Width = 0, int Height = 0, long RetryAfterMs = 0);
public record AlbumDescription(string Text, string Source);
public record AlbumPresentationColors(string Background, string? Text1, string? Text2, string? Text3, string? Text4);
public record AlbumPresentation(MotionArtResult Motion, AlbumDescription? Description = null, AlbumPresentationColors? Colors = null);
public record AlbumPresentationRequest(
    string Source,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? TrackId = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? AlbumId = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string[]? Artists = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Album = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] bool Motion = false);
/// <summary>Entry of POST /api/motion/resolve for an artist header video (shared/types/music.ts ArtistMotionEntry).</summary>
public record ArtistMotionEntry(string Name, string[] Albums, string? ArtistId = null) { public string Source => "artist"; }
public record ArtworkResult(string Path, string[] Palette, int Width = 0, int Height = 0, string Key = "");
public record AssetPath(string Path);
public record BackendStatus(bool Online, bool ConversionPaused, string Version, string? DesktopInstance);
public record ImportJob(string Id, string Filename, string State, string? TrackId, string? Error, long CreatedAt);
public record AudioAnalysis(double Time, float Bass, float Mid, float High);
