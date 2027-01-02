using System.Diagnostics;
using System.IO.Pipes;
using System.Text;
using System.Text.Json;
using System.Threading.Channels;
using Openfy.Core;

namespace Openfy.Windows.Services;

// Separate from the library protocol: no HTTP route, request logging or command-line session data.
internal sealed class FriendsChannel : IDisposable
{
    private readonly NamedPipeServerStream pipe;
    private readonly Channel<string> outgoing = Channel.CreateBounded<string>(256);
    private readonly CancellationTokenSource stop = new();
    internal event Action<JsonElement>? Message;
    internal FriendsChannel(ProcessStartInfo start)
    {
        var name = "openfy-friends-" + Guid.NewGuid().ToString("N");
        pipe = new(name, PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.CurrentUserOnly | PipeOptions.Asynchronous);
        start.Environment["OPENFY_FRIENDS_PIPE"] = @"\\.\pipe\" + name;
        start.ArgumentList.Add("--import");
        start.ArgumentList.Add(new Uri(Path.Combine(AppContext.BaseDirectory, "Assets", "Social", "pipe.mjs")).AbsoluteUri);
        _ = Task.Run(() => RunAsync(stop.Token));
    }
    internal bool Send(object message) => outgoing.Writer.TryWrite(JsonSerializer.Serialize(message, Contracts.Json));

    private async Task RunAsync(CancellationToken token)
    {
        try
        {
            await pipe.WaitForConnectionAsync(token);
            using var input = new StreamReader(pipe, Encoding.UTF8, leaveOpen: true);
            using var output = new StreamWriter(pipe, new UTF8Encoding(false), leaveOpen: true) { AutoFlush = true };
            async Task WriteAsync()
            {
                await foreach (var line in outgoing.Reader.ReadAllAsync(token))
                    await output.WriteLineAsync(line.AsMemory(), token);
            }
            async Task ReadAsync()
            {
                while (await input.ReadLineAsync(token) is { Length: <= 50331648 } line)
                    Message?.Invoke(JsonSerializer.Deserialize<JsonElement>(line));
            }
            var read = ReadAsync();
            var write = WriteAsync();
            await Task.WhenAny(read, write);
            stop.Cancel();
            await Task.WhenAll(read, write);
        }
        catch (Exception e) when (e is IOException or OperationCanceledException or ObjectDisposedException or JsonException) { }
        finally
        {
            outgoing.Writer.TryComplete();
            if (!disposed) Message?.Invoke(JsonSerializer.SerializeToElement(new { action = "failed" }));
        }
    }

    private volatile bool disposed;
    public void Dispose()
    {
        disposed = true;
        stop.Cancel();
        pipe.Dispose();
    }
}
