using System.Text.Json;
using Openfy.Core;
using Xunit;

public sealed class ContactReportTests
{
    private static readonly JsonElement Root = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "contact-report-contract.json"))).RootElement;
    private static string Text(JsonElement row, string name) => row.GetProperty(name).GetString()!;
    private static (string, string)[] Lines(JsonElement row, string name) =>
        row.GetProperty(name).EnumerateArray().Select(pair => (pair[0].GetString()!, pair[1].GetString()!)).ToArray();

    [Fact]
    public void MatchesSharedContract()
    {
        Assert.Equal(Text(Root, "address"), ContactReport.Address);
        Assert.Equal(Root.GetProperty("maxMailto").GetInt32(), ContactReport.MaxMailto);
        Assert.Equal(Root.GetProperty("maxLogChars").GetInt32(), ContactReport.MaxLogChars);
        Assert.Equal(Root.GetProperty("platforms").Deserialize<string[]>(), ContactReport.Platforms);
        Assert.Contains("macOS", ContactReport.Platforms);
        Assert.Equal(Root.GetProperty("areas").Deserialize<string[]>(), ContactReport.Areas.Select(area => area.Id));
        Assert.Equal(Root.GetProperty("frequencies").Deserialize<string[]>(), ContactReport.Frequencies);
        foreach (var row in Root.GetProperty("subject").EnumerateArray())
            Assert.Equal(Text(row, "result"), ContactReport.Subject(Text(row, "kind") == "bug", Text(row, "area"), Text(row, "platform"), Text(row, "version"), Text(row, "build")));
        foreach (var row in Root.GetProperty("redact").EnumerateArray())
        {
            Assert.Equal(Text(row, "output"), ContactReport.Redact(Text(row, "input")));
            Assert.Equal(Text(row, "output"), ContactReport.Redact(Text(row, "output")));
        }
        foreach (var row in Root.GetProperty("message").EnumerateArray()) Assert.Equal(Text(row, "result"), ContactReport.Message(Lines(row, "fields")));
        foreach (var row in Root.GetProperty("errors").EnumerateArray()) Assert.Equal(row.GetProperty("result").Deserialize<string[]>(), ContactReport.RecentErrors(Text(row, "input")));
        foreach (var row in Root.GetProperty("tail").EnumerateArray()) Assert.Equal(Text(row, "result"), ContactReport.Tail(Text(row, "input"), row.GetProperty("limit").GetInt32()));
        foreach (var row in Root.GetProperty("report").EnumerateArray())
            Assert.Equal(Text(row, "result"), ContactReport.Report(Text(row, "subject"), Text(row, "message"), Lines(row, "technical"), Lines(row, "logs")));
        foreach (var row in Root.GetProperty("mailto").EnumerateArray())
            Assert.Equal((Text(row, "url"), row.GetProperty("truncated").GetBoolean()),
                ContactReport.Mailto(Text(row, "subject"), Text(row, "message"), Lines(row, "technical"), row.GetProperty("errors").Deserialize<string[]>()!));
    }

    [Fact]
    public void KeepsThePreviousSessionLogs()
    {
        var directory = Path.Combine(Path.GetTempPath(), "openfy-session-" + Guid.NewGuid().ToString("N"));
        try
        {
            Directory.CreateDirectory(directory);
            File.WriteAllText(Path.Combine(directory, "native.jsonl"), "old native");
            File.WriteAllText(Path.Combine(directory, "backend.jsonl"), "old backend");
            SessionLog.Rotate(directory);
            Assert.Equal("old native", File.ReadAllText(Path.Combine(directory, "native.previous.jsonl")));
            Assert.Equal("old backend", File.ReadAllText(Path.Combine(directory, "backend.previous.jsonl")));
            Assert.Equal("", File.ReadAllText(Path.Combine(directory, "native.jsonl")));
            Assert.Equal("", File.ReadAllText(Path.Combine(directory, "backend.jsonl")));
        }
        finally { Directory.Delete(directory, true); }
    }
}
