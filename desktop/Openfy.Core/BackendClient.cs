using System.Net.Http.Json;
using System.Text.Json;

namespace Openfy.Core;

public sealed class BackendClient : IDisposable
{
    public HttpClient Http { get; } = new() { Timeout = TimeSpan.FromSeconds(30) };
    public void SetPort(int port) { var address = new Uri($"http://127.0.0.1:{port}/"); if (Http.BaseAddress != address) Http.BaseAddress = address; }
    // Large JSON snapshots and request serialization must not run on WinUI,
    // including when a buffered localhost response completes synchronously.
    public Task<T> GetAsync<T>(string path, CancellationToken cancellation = default)
        => Task.Run(() => GetCoreAsync<T>(path, cancellation), cancellation);
    private async Task<T> GetCoreAsync<T>(string path, CancellationToken cancellation)
    {
        var elapsed = System.Diagnostics.Stopwatch.StartNew();
        SessionLog.Write("http.GET", "started", path.Split('?')[0]);
        try {
            using var response = await Http.GetAsync(path, cancellation);
            await EnsureAsync(response);
            var result = (await response.Content.ReadFromJsonAsync<T>(Contracts.Json, cancellation))!;
            SessionLog.Write("http.GET", "completed", path.Split('?')[0], elapsed.Elapsed.TotalMilliseconds, (int)response.StatusCode);
            return result;
        } catch (Exception error) { SessionLog.Write("http.GET", "failed", path.Split('?')[0], elapsed.Elapsed.TotalMilliseconds, error: error); Alerts.Mark(error, Alerts.OperationFor("GET", path)); throw; }
    }
    /// <summary>Asks the audio proxy why a YouTube stream failed; the decoder hides the HTTP answer.</summary>
    public Task<(PlaybackFailureKind Kind, AlertFailure Failure)> StreamFailureAsync(string videoId) => Task.Run(async () => {
        try {
            using var request = new HttpRequestMessage(HttpMethod.Get, $"api/music/youtube/{Uri.EscapeDataString(videoId)}/stream");
            request.Headers.Range = new(0, 0);
            using var response = await Http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead);
            // The stream answers now: the failure was a cut.
            if (response.IsSuccessStatusCode) return (PlaybackFailureKind.Transport, new());
            JsonElement data = default;
            try { data = (await response.Content.ReadFromJsonAsync<JsonElement>()).GetProperty("data"); } catch { }
            var failure = new AlertFailure(null, Label(data, "code"), (int)response.StatusCode, Label(data, "availability"), Label(data, "accessReason"));
            return (QueueRecovery.Classify(failure.Code, failure.Status, failure.Availability, failure.AccessReason), failure);
        } catch (Exception error) when (error is HttpRequestException or OperationCanceledException or IOException) { return (PlaybackFailureKind.Transport, new AlertFailure()); }
    });
    public Task<T> SendAsync<T>(string path, HttpMethod method, object? body = null, CancellationToken cancellation = default)
        => Task.Run(() => SendCoreAsync<T>(path, method, body, cancellation), cancellation);
    public Task<(AlbumPresentation Presentation, long RetryAfterMs)> AlbumPresentationAsync(AlbumPresentationRequest request, CancellationToken cancellation = default)
        => Task.Run(async () => {
            long retryAfter = 0;
            var result = await SendCoreAsync<AlbumPresentation>("api/albums/presentation", HttpMethod.Post, request, cancellation,
                response => retryAfter = RetryAfterMilliseconds(response));
            return (result, retryAfter);
        }, cancellation);

    // Spotify import (shared/types/spotify-import.ts). The current job endpoint answers null (possibly as an empty body).
    public Task<SpotifyImportJob?> SpotifyImportJobAsync(CancellationToken cancellation = default)
        => Task.Run(async () => {
            using var response = await Http.GetAsync(SpotifyImport.Root, cancellation);
            await EnsureAsync(response);
            string text = await response.Content.ReadAsStringAsync(cancellation);
            return string.IsNullOrWhiteSpace(text) ? null : JsonSerializer.Deserialize<SpotifyImportJob?>(text, Contracts.Json);
        }, cancellation);
    /// <summary>Streams the export as the raw request body; parsing a large archive can exceed the default timeout.</summary>
    public Task<SpotifyImportJob> UploadSpotifyExportAsync(Stream content, long? length, CancellationToken cancellation = default)
        => Task.Run(async () => {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
            timeout.CancelAfter(TimeSpan.FromMinutes(5));
            using var request = new HttpRequestMessage(HttpMethod.Post, SpotifyImport.Root) { Content = new StreamContent(content) };
            request.Content.Headers.ContentType = new System.Net.Http.Headers.MediaTypeHeaderValue("application/octet-stream");
            if (length is { } bytes) request.Content.Headers.ContentLength = bytes;
            var elapsed = System.Diagnostics.Stopwatch.StartNew();
            SessionLog.Write("http.POST", "started", SpotifyImport.Root);
            try {
                using var response = await UploadHttp.SendAsync(request, timeout.Token);
                await EnsureAsync(response);
                var job = (await response.Content.ReadFromJsonAsync<SpotifyImportJob>(Contracts.Json, timeout.Token))!;
                SessionLog.Write("http.POST", "completed", SpotifyImport.Root, elapsed.Elapsed.TotalMilliseconds, (int)response.StatusCode);
                return job;
            } catch (Exception error) { SessionLog.Write("http.POST", "failed", SpotifyImport.Root, elapsed.Elapsed.TotalMilliseconds, error: error); throw; }
        }, cancellation);
    public Task<SpotifyImportJob> StartSpotifyImportAsync(string id, CancellationToken cancellation = default)
        => SendAsync<SpotifyImportJob>(SpotifyImport.StartPath(id), HttpMethod.Post, null, cancellation);
    public Task<SpotifyReviewItem[]> SpotifyReviewAsync(string id, CancellationToken cancellation = default)
        => GetAsync<SpotifyReviewItem[]>(SpotifyImport.ReviewPath(id), cancellation);
    public Task<SpotifyTrackResult> ResolveSpotifyReviewAsync(string id, int index, string? videoId, CancellationToken cancellation = default)
        => SendAsync<SpotifyTrackResult>(SpotifyImport.ReviewPath(id), HttpMethod.Post, new SpotifyReviewChoice(index, videoId), cancellation);
    public Task<SpotifyImportJob> CancelSpotifyImportAsync(string id, CancellationToken cancellation = default)
        => SendAsync<SpotifyImportJob>(SpotifyImport.JobPath(id), HttpMethod.Delete, null, cancellation);
    private HttpClient? uploadHttp;
    private HttpClient UploadHttp
    {
        get {
            var client = uploadHttp ??= new HttpClient { Timeout = Timeout.InfiniteTimeSpan };
            if (client.BaseAddress != Http.BaseAddress) client.BaseAddress = Http.BaseAddress;
            return client;
        }
    }

    private async Task<T> SendCoreAsync<T>(string path, HttpMethod method, object? body, CancellationToken cancellation, Action<HttpResponseMessage>? readHeaders = null)
    {
        using var request = new HttpRequestMessage(method, path) { Content = body is null ? null : JsonContent.Create(body, options: Contracts.Json) };
        var elapsed = System.Diagnostics.Stopwatch.StartNew();
        SessionLog.Write("http." + method, "started", path.Split('?')[0]);
        try {
            using var response = await Http.SendAsync(request, cancellation);
            await EnsureAsync(response);
            readHeaders?.Invoke(response);
            var result = (await response.Content.ReadFromJsonAsync<T>(Contracts.Json, cancellation))!;
            SessionLog.Write("http." + method, "completed", path.Split('?')[0], elapsed.Elapsed.TotalMilliseconds, (int)response.StatusCode);
            return result;
        } catch (Exception error) { SessionLog.Write("http." + method, "failed", path.Split('?')[0], elapsed.Elapsed.TotalMilliseconds, error: error); Alerts.Mark(error, Alerts.OperationFor(method.Method, path)); throw; }
    }
    private static async Task EnsureAsync(HttpResponseMessage response)
    {
        if (response.IsSuccessStatusCode) return;
        string message = "No se pudo completar la operación.";
        JsonElement data = default;
        try {
            var body = await response.Content.ReadFromJsonAsync<JsonElement>();
            if (body.TryGetProperty("data", out var labels)) data = labels;
            message = body.GetProperty("message").GetString() ?? message;
        } catch { }
        var failure = new HttpRequestException(message, null, response.StatusCode);
        failure.Data["Code"] = Label(data, "code"); failure.Data["Availability"] = Label(data, "availability"); failure.Data["AccessReason"] = Label(data, "accessReason");
        long retryMs = RetryAfterMilliseconds(response);
        if (retryMs > 0) failure.Data["RetryAfterMs"] = retryMs;
        throw failure;
    }

    private static string? Label(JsonElement data, string name) => data.ValueKind == JsonValueKind.Object && data.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;

    private static long RetryAfterMilliseconds(HttpResponseMessage response)
    {
        var retry = response.Headers.RetryAfter;
        double? retryMs = retry?.Delta?.TotalMilliseconds;
        if (retryMs == null && retry?.Date is { } date) retryMs = (date - DateTimeOffset.UtcNow).TotalMilliseconds;
        return retryMs > 0 ? (long)Math.Min(retryMs.Value, 30L * 24 * 3_600_000) : 0;
    }
    public void Dispose() { Http.Dispose(); uploadHttp?.Dispose(); }
}
