using System.Text.Json;
using Openfy.Core;
using Xunit;

/// <summary>Kinetic lyrics («Escenas» Big Picture) against tests/fixtures/kinetic-lyrics-contract.json, like the PWA.</summary>
public sealed class KineticTests
{
    static readonly JsonElement Fixture = JsonSerializer.Deserialize<JsonElement>(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "kinetic-lyrics-contract.json")));
    static double? Nullable(JsonElement value) => value.ValueKind == JsonValueKind.Null ? null : value.GetDouble();

    [Fact]
    public void PinsTheConstants()
    {
        var constants = Fixture.GetProperty("constants");
        Assert.Equal(constants.GetProperty("wordInMs").GetInt32(), Kinetic.WordInMs);
        Assert.Equal(constants.GetProperty("sceneFadeMs").GetInt32(), Kinetic.SceneFadeMs);
        Assert.Equal(constants.GetProperty("gap").GetDouble(), Kinetic.Gap);
        Assert.Equal(constants.GetProperty("linger").GetDouble(), Kinetic.Linger);
        Assert.Equal(constants.GetProperty("lead").GetDouble(), Kinetic.Lead);
        Assert.Equal(constants.GetProperty("sectionLines").GetInt32(), Kinetic.SectionLines);
        Assert.Equal(constants.GetProperty("minWord").GetDouble(), Kinetic.MinWord);
        Assert.Equal(constants.GetProperty("maxWordPerToken").GetDouble(), Kinetic.MaxWordPerToken);
        Assert.Equal(constants.GetProperty("defaultWordPerToken").GetDouble(), Kinetic.DefaultWordPerToken);
    }

    [Fact]
    public void FallsBackToTheClassicStyle()
    {
        foreach (var example in Fixture.GetProperty("styles").EnumerateArray())
        {
            var input = example.GetProperty("input");
            Assert.Equal(example.GetProperty("expected").GetString(), Kinetic.BigPictureStyle(input.ValueKind == JsonValueKind.String ? input.GetString() : null));
        }
    }

    [Fact]
    public void HashesUtf8WithFnv1a()
    {
        foreach (var example in Fixture.GetProperty("hashes").EnumerateArray())
            Assert.Equal(example.GetProperty("expected").GetUInt32(), Kinetic.Fnv1a(example.GetProperty("input").GetString()!));
    }

    [Fact]
    public void InterpolatesWordsLikeThePwa()
    {
        foreach (var example in Fixture.GetProperty("interpolation").EnumerateArray())
        {
            var line = example.GetProperty("line").Deserialize<LyricsLine>(Contracts.Json)!;
            var actual = Kinetic.InterpolateWords(line, Nullable(example.GetProperty("nextTime")));
            var expected = example.GetProperty("expected").EnumerateArray().ToArray();
            Assert.Equal(expected.Length, actual.Count);
            for (int i = 0; i < expected.Length; i++)
            {
                Assert.Equal(expected[i].GetProperty("text").GetString(), actual[i].Text);
                Assert.Equal(expected[i].GetProperty("time").GetDouble(), actual[i].Time);
                Assert.Equal(expected[i].GetProperty("end").GetDouble(), actual[i].End);
            }
        }
    }

    [Fact]
    public void BuildsWordsStacksAndSectionsLikeThePwa()
    {
        foreach (var song in Fixture.GetProperty("songs").EnumerateArray())
        {
            var trackId = song.GetProperty("trackId").GetString()!;
            var lines = song.GetProperty("lines").Deserialize<LyricsLine[]>(Contracts.Json)!;
            var words = Kinetic.Words(lines, trackId);
            var expectedWords = song.GetProperty("words").EnumerateArray().ToArray();
            Assert.Equal(expectedWords.Length, words.Count);
            for (int i = 0; i < words.Count; i++)
            {
                var e = expectedWords[i];
                var expectedIcon = e.TryGetProperty("icon", out var iconProp) && iconProp.ValueKind == JsonValueKind.String ? iconProp.GetString() : null;
                Assert.Equal(new KineticWord(e.GetProperty("text").GetString()!, e.GetProperty("time").GetDouble(), e.GetProperty("end").GetDouble(),
                    e.GetProperty("line").GetInt32(), e.GetProperty("word").GetInt32(), e.GetProperty("style").GetString()!, expectedIcon), words[i]);
                if (i > 0)
                {
                    Assert.False(words[i].Style == "box" && words[i - 1].Style == "box");
                    Assert.False(words[i].Style == "icon" && words[i - 1].Style == "icon");
                }
            }
            var sections = Kinetic.Sections(words, trackId);
            var expectedSections = song.GetProperty("sections").EnumerateArray()
                .Select(s => new SceneSection(s.GetProperty("index").GetInt32(), s.GetProperty("start").GetDouble(), s.GetProperty("scene").GetString()!)).ToList();
            Assert.Equal(expectedSections, sections);
            foreach (var stack in song.GetProperty("stacks").EnumerateArray())
            {
                var actual = Kinetic.Stack(words, stack.GetProperty("position").GetDouble());
                AssertWord(stack.GetProperty("prev"), actual.Prev);
                AssertWord(stack.GetProperty("current"), actual.Current);
                AssertWord(stack.GetProperty("next"), actual.Next);
                Assert.Equal(stack.GetProperty("progress").GetDouble(), Math.Round(actual.Progress, 3, MidpointRounding.AwayFromZero), 6);
            }
            foreach (var scene in song.GetProperty("scenes").EnumerateArray())
                Assert.Equal(scene.GetProperty("section").GetInt32(), Kinetic.SceneAt(sections, scene.GetProperty("position").GetDouble()).Index);
        }
    }

    [Fact]
    public void UsesOneSectionWithoutLyrics()
    {
        var empty = Fixture.GetProperty("emptySong");
        var section = Assert.Single(Kinetic.Sections([], empty.GetProperty("trackId").GetString()!));
        var expected = empty.GetProperty("sections")[0];
        Assert.Equal(new SceneSection(0, 0, expected.GetProperty("scene").GetString()!), section);
    }

    [Fact]
    public void EmbedsEverySemanticLyricIconGeometry()
    {
        var icons = Kinetic.LyricIcons;
        Assert.Equal(33, icons.Count);
        foreach (var (name, glyph) in icons)
        {
            Assert.True(glyph.Paths.Length > 0, $"Missing paths for {name}");
            foreach (var d in glyph.Paths) Assert.False(string.IsNullOrWhiteSpace(d));
        }
        Assert.Equal("star", Kinetic.LyricIcon("«Star's!»"));
        Assert.Equal("heart", Kinetic.LyricIcon("¡Corazón!"));
        Assert.Null(Kinetic.LyricIcon("missing"));
    }

    static void AssertWord(JsonElement expected, KineticWord? actual)
    {
        if (expected.ValueKind == JsonValueKind.Null) { Assert.Null(actual); return; }
        Assert.NotNull(actual);
        Assert.Equal(expected.GetProperty("line").GetInt32(), actual!.Line);
        Assert.Equal(expected.GetProperty("word").GetInt32(), actual.Word);
    }
}
