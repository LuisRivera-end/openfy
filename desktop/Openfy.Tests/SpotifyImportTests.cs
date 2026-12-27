using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using Openfy.Core;
using Xunit;

namespace Openfy.Tests;

public class SpotifyImportTests
{
    private const string JobJson = """
        {"id":"job-1","phase":"running","createdAt":"2026-12-10T00:00:00.000Z",
         "totals":{"tracks":3,"saved":2,"playlists":1},
         "progress":{"processed":2,"matched":1,"review":1,"missing":0,"omitted":0}}
        """;

    [Fact]
    public void JobDeserializesWithDerivedState()
    {
        var job = JsonSerializer.Deserialize<SpotifyImportJob>(JobJson, Contracts.Json)!;
        Assert.Equal("job-1", job.Id);
        Assert.Equal(SpotifyImport.Running, job.Phase);
        Assert.Equal(new SpotifyImportTotals(3, 2, 1), job.Totals);
        Assert.Equal(new SpotifyImportProgress(2, 1, 1, 0, 0), job.Progress);
        Assert.Null(job.Error);
        Assert.True(job.Active);
        Assert.Equal(67, job.ProcessedPercent);
        Assert.Equal(0, (job with { Totals = new(0, 0, 0) }).ProcessedPercent);
        Assert.False((job with { Phase = SpotifyImport.Failed, Error = "x" }).Active);
        Assert.True((job with { Phase = SpotifyImport.Paused }).Active);
    }

    [Fact]
    public void ReviewItemsDeserialize()
    {
        const string json = """
            [{"index":4,"track":{"title":"Song","artists":["A","B"],"album":"Al","durationMs":201000},"status":"review",
              "candidates":[{"videoId":"abcdefghijk","title":"Song","artists":["A"],"album":null,"artwork":null,"duration":201}]},
             {"index":7,"track":{"title":"Gone","artists":["C"]},"status":"missing","candidates":[]}]
            """;
        var items = JsonSerializer.Deserialize<SpotifyReviewItem[]>(json, Contracts.Json)!;
        Assert.Equal(2, items.Length);
        Assert.Equal(4, items[0].Index);
        Assert.Equal(["A", "B"], items[0].Track.Artists);
        Assert.Equal(201000, items[0].Track.DurationMs);
        Assert.Equal("abcdefghijk", items[0].Candidates[0].VideoId);
        Assert.Equal(201, items[0].Candidates[0].Duration);
        Assert.Equal("missing", items[1].Status);
        Assert.Null(items[1].Track.Album);
        Assert.Empty(items[1].Candidates);
    }

    [Fact]
    public void OmitChoiceSendsExplicitNull()
    {
        Assert.Equal("""{"index":3,"videoId":null}""", JsonSerializer.Serialize(new SpotifyReviewChoice(3, null), Contracts.Json));
        Assert.Equal("""{"index":3,"videoId":"abcdefghijk"}""", JsonSerializer.Serialize(new SpotifyReviewChoice(3, "abcdefghijk"), Contracts.Json));
    }

    [Fact]
    public void PathsEscapeTheJobId()
    {
        Assert.Equal("api/spotify-import/a%2Fb/start", SpotifyImport.StartPath("a/b"));
        Assert.Equal("api/spotify-import/j/review", SpotifyImport.ReviewPath("j"));
        Assert.Equal("api/spotify-import/j", SpotifyImport.JobPath("j"));
        Assert.True(SpotifyImport.HasServerMessage(HttpStatusCode.UnsupportedMediaType));
        Assert.False(SpotifyImport.HasServerMessage(HttpStatusCode.InternalServerError));
    }

    [Theory]
    [InlineData("")]
    [InlineData("null")]
    public async Task CurrentJobIsNullWhenThereIsNone(string body)
    {
        var (result, request) = await Exchange(api => api.SpotifyImportJobAsync(), body.Length == 0 ? 204 : 200, body);
        Assert.Null(result);
        Assert.StartsWith("GET /api/spotify-import HTTP/1.1", request.Line);
    }

    [Fact]
    public async Task UploadStreamsTheRawBody()
    {
        byte[] payload = Encoding.UTF8.GetBytes("PK\u0003\u0004fake-zip");
        var (job, request) = await Exchange(api => api.UploadSpotifyExportAsync(new MemoryStream(payload), payload.Length), 200, JobJson);
        Assert.Equal("job-1", job.Id);
        Assert.StartsWith("POST /api/spotify-import HTTP/1.1", request.Line);
        Assert.Equal("application/octet-stream", request.Headers["content-type"]);
        Assert.Equal(payload, request.Body);
    }

    [Fact]
    public async Task ActionsUseTheContractPaths()
    {
        var (_, start) = await Exchange(api => api.StartSpotifyImportAsync("job-1"), 200, JobJson);
        Assert.StartsWith("POST /api/spotify-import/job-1/start ", start.Line);
        var (items, review) = await Exchange(api => api.SpotifyReviewAsync("job-1"), 200, "[]");
        Assert.Empty(items);
        Assert.StartsWith("GET /api/spotify-import/job-1/review ", review.Line);
        var (result, resolve) = await Exchange(api => api.ResolveSpotifyReviewAsync("job-1", 2, null), 200, """{"status":"omitted","candidates":[]}""");
        Assert.Equal("omitted", result.Status);
        Assert.StartsWith("POST /api/spotify-import/job-1/review ", resolve.Line);
        Assert.Equal("""{"index":2,"videoId":null}""", Encoding.UTF8.GetString(resolve.Body));
        var (_, cancel) = await Exchange(api => api.CancelSpotifyImportAsync("job-1"), 200, JobJson.Replace("running", "cancelled"));
        Assert.StartsWith("DELETE /api/spotify-import/job-1 ", cancel.Line);
    }

    [Fact]
    public async Task ServerMessageSurvivesRejection()
    {
        var error = await Assert.ThrowsAsync<HttpRequestException>(() =>
            Exchange(api => api.UploadSpotifyExportAsync(new MemoryStream([1]), 1), 415, """{"message":"No se reconoce el archivo."}"""));
        Assert.Equal(HttpStatusCode.UnsupportedMediaType, error.StatusCode);
        Assert.Equal("No se reconoce el archivo.", error.Message);
    }

    private static async Task<string> ReadLine(Stream stream, CancellationToken cancellation)
    {
        var line = new StringBuilder();
        var one = new byte[1];
        while (await stream.ReadAsync(one, cancellation) > 0 && one[0] != 10) if (one[0] != 13) line.Append((char)one[0]);
        return line.ToString();
    }

    private sealed record Captured(string Line, Dictionary<string, string> Headers, byte[] Body);

    /// <summary>One request against a loopback socket that answers with the given status and body.</summary>
    private static async Task<(T Result, Captured Request)> Exchange<T>(Func<BackendClient, Task<T>> call, int status, string body)
    {
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        using var api = new BackendClient();
        api.SetPort(((IPEndPoint)listener.LocalEndpoint).Port);
        try
        {
            var pending = call(api);
            using var connection = await listener.AcceptTcpClientAsync(timeout.Token);
            using var stream = connection.GetStream();
            var head = new List<byte>();
            while (head.Count < 4 || !(head[^4] == '\r' && head[^3] == '\n' && head[^2] == '\r' && head[^1] == '\n'))
            {
                var one = new byte[1];
                if (await stream.ReadAsync(one, timeout.Token) == 0) break;
                head.Add(one[0]);
            }
            var lines = Encoding.ASCII.GetString(head.ToArray()).Split("\r\n", StringSplitOptions.RemoveEmptyEntries);
            var headers = lines.Skip(1).Select(line => line.Split(':', 2)).ToDictionary(p => p[0].Trim().ToLowerInvariant(), p => p[1].Trim());
            byte[] requestBody = [];
            if (headers.TryGetValue("content-length", out var length))
            {
                requestBody = new byte[int.Parse(length)];
                await stream.ReadExactlyAsync(requestBody, timeout.Token);
            }
            else if (headers.TryGetValue("transfer-encoding", out var encoding) && encoding.Contains("chunked"))
            {
                // JsonContent has no precomputed length, so HttpClient sends it chunked.
                var chunks = new MemoryStream();
                while (true)
                {
                    int size = Convert.ToInt32(await ReadLine(stream, timeout.Token), 16);
                    var chunk = new byte[size + 2];
                    await stream.ReadExactlyAsync(chunk, timeout.Token);
                    if (size == 0) break;
                    chunks.Write(chunk, 0, size);
                }
                requestBody = chunks.ToArray();
            }
            byte[] reply = Encoding.UTF8.GetBytes(body);
            string reason = status switch { 200 => "OK", 204 => "No Content", _ => "Error" };
            string contentHeaders = status == 204 ? "" : $"Content-Type: application/json\r\nContent-Length: {reply.Length}\r\n";
            await stream.WriteAsync(Encoding.ASCII.GetBytes($"HTTP/1.1 {status} {reason}\r\n{contentHeaders}Connection: close\r\n\r\n"), timeout.Token);
            if (status != 204) await stream.WriteAsync(reply, timeout.Token);
            return (await pending, new Captured(lines[0], headers, requestBody));
        }
        finally { listener.Stop(); }
    }
}
