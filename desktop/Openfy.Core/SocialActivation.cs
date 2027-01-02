using System.IO.Pipes;
using System.Text;

namespace Openfy.Core;

/// One bounded, non-secret social reference. This pipe never accepts command lines or library pairing credentials.
public static class SocialActivation
{
    public static string? Parse(string[] args)
    {
        var index = Array.IndexOf(args, "--open-social");
        return index >= 0 && args.Length == index + 2 && SocialContract.Link(args[index + 1]) ? args[index + 1] : null;
    }

    public static async Task<bool> SendAsync(string name, string link)
    {
        if (!SocialContract.Link(link)) return false;
        try
        {
            await using var pipe = new NamedPipeClientStream(".", name, PipeDirection.Out, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(2));
            await pipe.ConnectAsync(timeout.Token).ConfigureAwait(false);
            var bytes = Encoding.ASCII.GetBytes(link);
            await pipe.WriteAsync(new[] { (byte)bytes.Length }, timeout.Token).ConfigureAwait(false);
            await pipe.WriteAsync(bytes, timeout.Token).ConfigureAwait(false);
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or OperationCanceledException or TimeoutException) { return false; }
    }

    public static async Task ListenAsync(string name, Action<string> receive, CancellationToken stop)
    {
        while (!stop.IsCancellationRequested)
        {
            try
            {
                await using var pipe = new NamedPipeServerStream(name, PipeDirection.In, 1, PipeTransmissionMode.Byte,
                    PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly, 128, 128);
                await pipe.WaitForConnectionAsync(stop).ConfigureAwait(false);
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(stop);
                timeout.CancelAfter(TimeSpan.FromSeconds(2));
                byte[] length = new byte[1];
                await pipe.ReadExactlyAsync(length, timeout.Token).ConfigureAwait(false);
                if (length[0] is 0 or > 64) continue;
                byte[] payload = new byte[length[0]];
                await pipe.ReadExactlyAsync(payload, timeout.Token).ConfigureAwait(false);
                string link = Encoding.ASCII.GetString(payload);
                if (SocialContract.Link(link)) receive(link);
            }
            catch (OperationCanceledException) { if (stop.IsCancellationRequested) return; }
            catch (IOException) { if (!stop.IsCancellationRequested) await Task.Delay(200).ConfigureAwait(false); }
            catch (UnauthorizedAccessException) { return; }
        }
    }
}
