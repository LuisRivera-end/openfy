using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using Openfy.Core;

namespace Openfy.Windows.Services;

/// <summary>
/// Minimal TLS 1.2/1.3 HTTP/1.1 reverse proxy on LAN for the three Android sync routes.
/// Started before the Node backend so Windows Defender Firewall attributes the socket to Openfy.exe.
/// </summary>
public sealed class SyncLanServer : IAsyncDisposable
{
    private const int MaxConcurrentConnections = 16;
    private const int MaxEventsPerIp = 4;
    private static readonly TimeSpan IoTimeout = TimeSpan.FromSeconds(15);
    private static readonly TimeSpan MaxBodyTimeout = TimeSpan.FromSeconds(60);
    private static readonly TimeSpan ForwardTimeout = TimeSpan.FromSeconds(30);
    private static readonly TimeSpan ShutdownGracePeriod = TimeSpan.FromSeconds(3);

    private readonly SyncIdentity identity;
    private readonly SemaphoreSlim connectionSlots = new(MaxConcurrentConnections, MaxConcurrentConnections);
    private readonly HttpClient forwardClient = new() { Timeout = Timeout.InfiniteTimeSpan };
    private readonly CancellationTokenSource lifetime = new();
    private readonly object handlersGate = new();
    private readonly HashSet<Task> activeHandlers = new();
    private readonly object eventsGate = new();
    private readonly Dictionary<IPAddress, int> eventsByIp = new();
    private TcpListener? listener;
    private Task? acceptLoop;
    private int backendPort;
    private bool disposed;

    public int Port { get; private set; }
    public bool Running => listener != null && !disposed;

    public SyncLanServer(SyncIdentity identity)
    {
        this.identity = identity;
    }

    public void SetBackendPort(int port) => Volatile.Write(ref backendPort, port);

    public bool Start()
    {
        if (listener != null) return true;
        try
        {
            listener = BindListener(LanSync.PreferredPort);
            Port = ((IPEndPoint)listener.LocalEndpoint).Port;
            SessionLog.Write("sync.lan", "started", $"port={Port}");
            acceptLoop = Task.Run(() => AcceptLoopAsync(lifetime.Token));
            return true;
        }
        catch (Exception error)
        {
            SessionLog.Write("sync.lan", "failed", error: error);
            listener?.Stop();
            listener = null;
            Port = 0;
            return false;
        }
    }

    private static TcpListener BindListener(int preferredPort)
    {
        try
        {
            var preferred = new TcpListener(IPAddress.Any, preferredPort);
            preferred.Start();
            return preferred;
        }
        catch (SocketException)
        {
            var fallback = new TcpListener(IPAddress.Any, 0);
            fallback.Start();
            return fallback;
        }
    }

    private async Task AcceptLoopAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested && listener != null)
        {
            TcpClient? client = null;
            try
            {
                client = await listener.AcceptTcpClientAsync(ct);
                client.NoDelay = true;
                ConfigureKeepAlive(client.Client);
                if (!connectionSlots.Wait(0))
                {
                    client.Dispose();
                    continue;
                }

                var accepted = client;
                client = null;
                if (!TryStartHandler(accepted, ct))
                {
                    try { connectionSlots.Release(); } catch (ObjectDisposedException) { }
                    accepted.Dispose();
                }
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested)
            {
                client?.Dispose();
                break;
            }
            catch (ObjectDisposedException)
            {
                client?.Dispose();
                break;
            }
            catch (Exception error)
            {
                client?.Dispose();
                SessionLog.Write("sync.lan.accept", "failed", error: error);
            }
        }
    }

    private static void ConfigureKeepAlive(Socket socket)
    {
        try
        {
            socket.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.KeepAlive, true);
            socket.SetSocketOption(SocketOptionLevel.Tcp, SocketOptionName.TcpKeepAliveTime, 15);
            socket.SetSocketOption(SocketOptionLevel.Tcp, SocketOptionName.TcpKeepAliveInterval, 5);
            socket.SetSocketOption(SocketOptionLevel.Tcp, SocketOptionName.TcpKeepAliveRetryCount, 3);
        }
        catch (SocketException) { }
        catch (PlatformNotSupportedException) { }
    }

    private bool TryStartHandler(TcpClient accepted, CancellationToken ct)
    {
        Task handlerTask;
        lock (handlersGate)
        {
            if (disposed || ct.IsCancellationRequested) return false;
            handlerTask = Task.Run(async () =>
            {
                try
                {
                    await HandleClientAsync(accepted, ct);
                }
                finally
                {
                    try { connectionSlots.Release(); }
                    catch (ObjectDisposedException) { }
                }
            }, CancellationToken.None);
            activeHandlers.Add(handlerTask);
        }

        _ = handlerTask.ContinueWith(static (task, state) =>
        {
            var server = (SyncLanServer)state!;
            lock (server.handlersGate) server.activeHandlers.Remove(task);
        }, this, CancellationToken.None, TaskContinuationOptions.ExecuteSynchronously, TaskScheduler.Default);
        return true;
    }

    private bool TryAcquireEventsSlot(IPAddress? remoteIp)
    {
        if (remoteIp == null) return true;
        lock (eventsGate)
        {
            eventsByIp.TryGetValue(remoteIp, out int count);
            if (count >= MaxEventsPerIp) return false;
            eventsByIp[remoteIp] = count + 1;
            return true;
        }
    }

    private void ReleaseEventsSlot(IPAddress? remoteIp)
    {
        if (remoteIp == null) return;
        lock (eventsGate)
        {
            if (!eventsByIp.TryGetValue(remoteIp, out int count)) return;
            if (count <= 1) eventsByIp.Remove(remoteIp);
            else eventsByIp[remoteIp] = count - 1;
        }
    }

    private async Task HandleClientAsync(TcpClient client, CancellationToken ct)
    {
        using var _ = client;
        try
        {
            IPAddress? remoteIp = (client.Client.RemoteEndPoint as IPEndPoint)?.Address;
            if (remoteIp is { IsIPv4MappedToIPv6: true })
                remoteIp = remoteIp.MapToIPv4();

            using var ssl = new SslStream(client.GetStream(), leaveInnerStreamOpen: false);
            using (var handshakeCts = CancellationTokenSource.CreateLinkedTokenSource(ct))
            {
                handshakeCts.CancelAfter(IoTimeout);
                await ssl.AuthenticateAsServerAsync(new SslServerAuthenticationOptions
                {
                    ServerCertificate = identity.Certificate,
                    ClientCertificateRequired = false,
                    EnabledSslProtocols = SslProtocols.Tls12 | SslProtocols.Tls13,
                    CertificateRevocationCheckMode = X509RevocationMode.NoCheck,
                }, handshakeCts.Token);
            }

            var parsed = await ReadRequestHeadAsync(ssl, ct);
            if (parsed == null) return;
            if (parsed.ErrorStatus is int headError)
            {
                await WriteStatusAsync(ssl, headError, ct);
                return;
            }

            if (!TryGetRouteLimit(parsed.Method, parsed.Path, out int maxBodyBytes, out bool isEvents))
            {
                await WriteStatusAsync(ssl, 404, ct);
                return;
            }

            if (parsed.IsChunked)
            {
                await WriteStatusAsync(ssl, 411, ct);
                return;
            }

            if (parsed.ContentLength < 0)
            {
                await WriteStatusAsync(ssl, 400, ct);
                return;
            }

            if (parsed.ContentLength > maxBodyBytes)
            {
                await WriteStatusAsync(ssl, 413, ct);
                return;
            }

            byte[]? body = null;
            if (parsed.ContentLength > 0)
            {
                body = await ReadBodyAsync(ssl, parsed.LeftoverBody, (int)parsed.ContentLength, ct);
                if (body == null) return;
            }

            int port = Volatile.Read(ref backendPort);
            if (port <= 0)
            {
                await WriteStatusAsync(ssl, 503, ct);
                return;
            }

            if (isEvents)
            {
                if (!TryAcquireEventsSlot(remoteIp))
                {
                    await WriteStatusAsync(ssl, 429, ct);
                    return;
                }
                try
                {
                    await ForwardEventsAsync(ssl, port, parsed, ct);
                }
                finally
                {
                    ReleaseEventsSlot(remoteIp);
                }
            }
            else
            {
                await ForwardBufferedAsync(ssl, port, parsed, body, ct);
            }
        }
        catch (OperationCanceledException) { }
        catch (AuthenticationException) { }
        catch (IOException) { }
        catch (SocketException) { }
        catch (ObjectDisposedException) { }
        catch (Exception error)
        {
            SessionLog.Write("sync.lan.client", "failed", error: error);
        }
    }

    private sealed record ParsedRequest(
        string Method,
        string Path,
        string? Authorization,
        string? ContentType,
        string? Accept,
        long ContentLength,
        bool IsChunked,
        ReadOnlyMemory<byte> LeftoverBody,
        int? ErrorStatus = null);

    private static async Task<ParsedRequest?> ReadRequestHeadAsync(SslStream ssl, CancellationToken ct)
    {
        byte[] buffer = new byte[LanSync.MaxHeaderBytes];
        int total = 0;
        int headerEnd = -1;

        using var headCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        headCts.CancelAfter(IoTimeout);

        while (headerEnd < 0)
        {
            if (total >= buffer.Length)
                return new ParsedRequest("", "", null, null, null, 0, false, ReadOnlyMemory<byte>.Empty, 431);

            int read = await ssl.ReadAsync(buffer.AsMemory(total, buffer.Length - total), headCts.Token);
            if (read == 0) return null;
            total += read;
            headerEnd = IndexOfHeaderEnd(buffer.AsSpan(0, total));
        }

        string headText = Encoding.ASCII.GetString(buffer, 0, headerEnd);
        string[] lines = headText.Split("\r\n");
        if (lines.Length == 0)
            return new ParsedRequest("", "", null, null, null, 0, false, ReadOnlyMemory<byte>.Empty, 400);

        string[] requestLine = lines[0].Split(' ');
        if (requestLine.Length != 3 || !requestLine[2].StartsWith("HTTP/1.", StringComparison.OrdinalIgnoreCase))
            return new ParsedRequest("", "", null, null, null, 0, false, ReadOnlyMemory<byte>.Empty, 400);

        string method = requestLine[0].ToUpperInvariant();
        string path = requestLine[1];

        string? authorization = null;
        string? contentType = null;
        string? accept = null;
        long contentLength = 0;
        bool hasContentLength = false;
        bool isChunked = false;

        for (int i = 1; i < lines.Length; i++)
        {
            string line = lines[i];
            if (line.Length == 0) continue;
            int colon = line.IndexOf(':');
            if (colon <= 0)
                return new ParsedRequest("", "", null, null, null, 0, false, ReadOnlyMemory<byte>.Empty, 400);

            string name = line[..colon].Trim();
            string value = line[(colon + 1)..].Trim();

            if (name.Equals("Authorization", StringComparison.OrdinalIgnoreCase))
                authorization = value;
            else if (name.Equals("Content-Type", StringComparison.OrdinalIgnoreCase))
                contentType = value;
            else if (name.Equals("Accept", StringComparison.OrdinalIgnoreCase))
                accept = value;
            else if (name.Equals("Transfer-Encoding", StringComparison.OrdinalIgnoreCase))
            {
                if (value.Contains("chunked", StringComparison.OrdinalIgnoreCase))
                    isChunked = true;
            }
            else if (name.Equals("Content-Length", StringComparison.OrdinalIgnoreCase))
            {
                if (!long.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out long parsedLength)
                    || (hasContentLength && parsedLength != contentLength))
                {
                    contentLength = -1;
                }
                else
                {
                    contentLength = parsedLength;
                    hasContentLength = true;
                }
            }
        }

        int bodyOffset = headerEnd + 4;
        var leftover = total > bodyOffset ? buffer.AsMemory(bodyOffset, total - bodyOffset) : ReadOnlyMemory<byte>.Empty;
        return new ParsedRequest(method, path, authorization, contentType, accept, contentLength, isChunked, leftover);
    }

    private static int IndexOfHeaderEnd(ReadOnlySpan<byte> span)
    {
        ReadOnlySpan<byte> marker = "\r\n\r\n"u8;
        return span.IndexOf(marker);
    }

    private static bool TryGetRouteLimit(string method, string path, out int maxBodyBytes, out bool isEvents)
    {
        if (method == "POST" && path == LanSync.PairPath)
        {
            maxBodyBytes = LanSync.MaxPairBodyBytes;
            isEvents = false;
            return true;
        }
        if (method == "POST" && path == LanSync.ExchangePath)
        {
            maxBodyBytes = LanSync.MaxBodyBytes;
            isEvents = false;
            return true;
        }
        if (method == "GET" && path == LanSync.EventsPath)
        {
            maxBodyBytes = 0;
            isEvents = true;
            return true;
        }
        maxBodyBytes = 0;
        isEvents = false;
        return false;
    }

    private static TimeSpan ComputeBodyTimeout(int length)
    {
        double seconds = Math.Clamp(IoTimeout.TotalSeconds + length / (256.0 * 1024.0), IoTimeout.TotalSeconds, MaxBodyTimeout.TotalSeconds);
        return TimeSpan.FromSeconds(seconds);
    }

    private static async Task<byte[]?> ReadBodyAsync(SslStream ssl, ReadOnlyMemory<byte> leftover, int length, CancellationToken ct)
    {
        byte[] body = new byte[length];
        int offset = Math.Min(leftover.Length, length);
        if (offset > 0) leftover.Slice(0, offset).CopyTo(body);

        using var bodyCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        bodyCts.CancelAfter(ComputeBodyTimeout(length));

        while (offset < length)
        {
            int read = await ssl.ReadAsync(body.AsMemory(offset, length - offset), bodyCts.Token);
            if (read == 0) return null;
            offset += read;
        }
        return body;
    }

    private HttpRequestMessage BuildUpstreamRequest(int port, ParsedRequest parsed, byte[]? body)
    {
        var method = parsed.Method == "POST" ? HttpMethod.Post : HttpMethod.Get;
        var request = new HttpRequestMessage(method, $"http://127.0.0.1:{port}{parsed.Path}");

        if (!string.IsNullOrEmpty(parsed.Authorization))
            request.Headers.TryAddWithoutValidation("Authorization", parsed.Authorization);
        if (!string.IsNullOrEmpty(parsed.Accept))
            request.Headers.TryAddWithoutValidation("Accept", parsed.Accept);

        if (parsed.Method == "POST")
        {
            var content = new ByteArrayContent(body ?? []);
            if (!string.IsNullOrEmpty(parsed.ContentType))
                content.Headers.TryAddWithoutValidation("Content-Type", parsed.ContentType);
            content.Headers.ContentLength = body?.Length ?? 0;
            request.Content = content;
        }

        return request;
    }

    private async Task ForwardBufferedAsync(SslStream ssl, int port, ParsedRequest parsed, byte[]? body, CancellationToken ct)
    {
        using var request = BuildUpstreamRequest(port, parsed, body);
        using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeoutCts.CancelAfter(ForwardTimeout);

        HttpResponseMessage response;
        try
        {
            response = await forwardClient.SendAsync(request, HttpCompletionOption.ResponseContentRead, timeoutCts.Token);
        }
        catch (Exception error) when (error is HttpRequestException or SocketException or TaskCanceledException && !ct.IsCancellationRequested)
        {
            await WriteStatusAsync(ssl, 503, ct);
            return;
        }

        using (response)
        {
            byte[] responseBody = await response.Content.ReadAsByteArrayAsync(timeoutCts.Token);
            var sb = new StringBuilder();
            sb.Append("HTTP/1.1 ").Append((int)response.StatusCode).Append(' ').Append(ReasonPhrase((int)response.StatusCode)).Append("\r\n");
            sb.Append("Connection: close\r\n");
            sb.Append("Content-Length: ").Append(responseBody.Length.ToString(CultureInfo.InvariantCulture)).Append("\r\n");
            if (response.Content.Headers.ContentType is { } contentType)
                sb.Append("Content-Type: ").Append(contentType).Append("\r\n");
            if (response.Headers.TryGetValues("Cache-Control", out var cacheValues))
                sb.Append("Cache-Control: ").Append(string.Join(", ", cacheValues)).Append("\r\n");
            if (response.Headers.TryGetValues("Retry-After", out var retryValues))
                sb.Append("Retry-After: ").Append(string.Join(", ", retryValues)).Append("\r\n");
            sb.Append("\r\n");

            byte[] headerBytes = Encoding.ASCII.GetBytes(sb.ToString());
            await ssl.WriteAsync(headerBytes, ct);
            if (responseBody.Length > 0)
                await ssl.WriteAsync(responseBody, ct);
            await ssl.FlushAsync(ct);
        }
    }

    private async Task ForwardEventsAsync(SslStream ssl, int port, ParsedRequest parsed, CancellationToken ct)
    {
        using var request = BuildUpstreamRequest(port, parsed, null);
        using var connectCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        connectCts.CancelAfter(IoTimeout);

        HttpResponseMessage response;
        try
        {
            response = await forwardClient.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, connectCts.Token);
        }
        catch (Exception error) when (error is HttpRequestException or SocketException or TaskCanceledException && !ct.IsCancellationRequested)
        {
            await WriteStatusAsync(ssl, 503, ct);
            return;
        }

        using (response)
        {
            if (!response.IsSuccessStatusCode)
            {
                byte[] errorBody = await response.Content.ReadAsByteArrayAsync(ct);
                var errHeader = new StringBuilder();
                errHeader.Append("HTTP/1.1 ").Append((int)response.StatusCode).Append(' ').Append(ReasonPhrase((int)response.StatusCode)).Append("\r\n");
                errHeader.Append("Connection: close\r\n");
                errHeader.Append("Content-Length: ").Append(errorBody.Length.ToString(CultureInfo.InvariantCulture)).Append("\r\n");
                if (response.Content.Headers.ContentType is { } errorType)
                    errHeader.Append("Content-Type: ").Append(errorType).Append("\r\n");
                errHeader.Append("\r\n");
                await ssl.WriteAsync(Encoding.ASCII.GetBytes(errHeader.ToString()), ct);
                if (errorBody.Length > 0) await ssl.WriteAsync(errorBody, ct);
                await ssl.FlushAsync(ct);
                return;
            }

            var sb = new StringBuilder();
            sb.Append("HTTP/1.1 ").Append((int)response.StatusCode).Append(' ').Append(ReasonPhrase((int)response.StatusCode)).Append("\r\n");
            sb.Append("Connection: close\r\n");
            sb.Append("Cache-Control: no-cache\r\n");
            if (response.Content.Headers.ContentType is { } contentType)
                sb.Append("Content-Type: ").Append(contentType).Append("\r\n");
            else
                sb.Append("Content-Type: text/event-stream; charset=utf-8\r\n");
            sb.Append("\r\n");

            await ssl.WriteAsync(Encoding.ASCII.GetBytes(sb.ToString()), ct);
            await ssl.FlushAsync(ct);

            using var streamCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            var disconnectWatcher = Task.Run(async () =>
            {
                byte[] discard = new byte[64];
                try
                {
                    while (!streamCts.IsCancellationRequested)
                    {
                        int n = await ssl.ReadAsync(discard, streamCts.Token);
                        if (n == 0) break;
                    }
                }
                catch { }
                finally
                {
                    try { streamCts.Cancel(); } catch (ObjectDisposedException) { }
                }
            }, CancellationToken.None);

            try
            {
                await using var upstream = await response.Content.ReadAsStreamAsync(streamCts.Token);
                byte[] buffer = new byte[4096];
                while (!streamCts.IsCancellationRequested)
                {
                    int read = await upstream.ReadAsync(buffer, streamCts.Token);
                    if (read == 0) break;
                    await ssl.WriteAsync(buffer.AsMemory(0, read), streamCts.Token);
                    await ssl.FlushAsync(streamCts.Token);
                }
            }
            catch (OperationCanceledException) { }
            catch (IOException) { }
            finally
            {
                try { streamCts.Cancel(); } catch (ObjectDisposedException) { }
                await disconnectWatcher;
            }
        }
    }

    private static async Task WriteStatusAsync(SslStream ssl, int statusCode, CancellationToken ct)
    {
        string text = $"HTTP/1.1 {statusCode} {ReasonPhrase(statusCode)}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n";
        await ssl.WriteAsync(Encoding.ASCII.GetBytes(text), ct);
        await ssl.FlushAsync(ct);
    }

    private static string ReasonPhrase(int code) => code switch
    {
        200 => "OK",
        204 => "No Content",
        400 => "Bad Request",
        401 => "Unauthorized",
        403 => "Forbidden",
        404 => "Not Found",
        409 => "Conflict",
        411 => "Length Required",
        413 => "Payload Too Large",
        429 => "Too Many Requests",
        431 => "Request Header Fields Too Large",
        503 => "Service Unavailable",
        _ => "Status",
    };

    public async ValueTask DisposeAsync()
    {
        lock (handlersGate)
        {
            if (disposed) return;
            disposed = true;
        }
        try { lifetime.Cancel(); } catch (ObjectDisposedException) { }
        try { listener?.Stop(); } catch { }
        listener = null;
        if (acceptLoop != null)
        {
            try { await acceptLoop.WaitAsync(TimeSpan.FromSeconds(2)); } catch { }
        }

        Task[] inFlight;
        lock (handlersGate)
        {
            inFlight = [.. activeHandlers];
        }
        if (inFlight.Length > 0)
        {
            try { await Task.WhenAll(inFlight).WaitAsync(ShutdownGracePeriod); } catch { }
        }

        forwardClient.Dispose();
        connectionSlots.Dispose();
        lifetime.Dispose();
    }
}
