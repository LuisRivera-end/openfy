using System.Text.Json;
using Openfy.Core;
using Xunit;

namespace Openfy.Tests;

public sealed class SocialCropTests
{
    [Fact]
    public void MatchesSharedRectangle()
    {
        var folder = new DirectoryInfo(AppContext.BaseDirectory);
        while (!File.Exists(Path.Combine(folder!.FullName, "package.json"))) folder = folder.Parent;
        using var file = JsonDocument.Parse(File.ReadAllText(Path.Combine(folder.FullName, "tests", "fixtures", "social-crop-contract.json")));
        foreach (var item in file.RootElement.GetProperty("cases").EnumerateArray())
        {
            double[] Row(JsonElement e) => e.EnumerateArray().Select(x => x.GetDouble()).ToArray();
            (double, double) Point(JsonElement e) => (e.GetProperty("x").GetDouble(), e.GetProperty("y").GetDouble());
            var (size, view, c, move) = (Row(item.GetProperty("size")), Row(item.GetProperty("view")), item.GetProperty("crop"), item.GetProperty("move"));
            var crop = new SocialCrop(c.GetProperty("x").GetDouble(), c.GetProperty("y").GetDouble(), c.GetProperty("zoom").GetDouble());
            var box = crop.Place(size[0], size[1], view[0], view[1]);
            Same(Row(item.GetProperty("rect")), [box.X, box.Y, box.Width, box.Height]);
            var next = crop.Move(size[0], size[1], view[0], view[1], move.GetProperty("zoom").GetDouble(), Point(move.GetProperty("from")), Point(move.GetProperty("to")));
            Same(Row(move.GetProperty("result")), [next.X, next.Y, next.Zoom]);
        }
        static void Same(double[] expected, double[] actual) { for (int i = 0; i < expected.Length; i++) Assert.Equal(expected[i], actual[i], 4); }
    }
}
