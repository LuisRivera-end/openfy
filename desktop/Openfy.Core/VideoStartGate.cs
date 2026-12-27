namespace Openfy.Core;

/// <summary>One selection only. The decoder signals readiness on the UI thread and the audio
/// monitor starts the timeout only once its own playback buffer is full enough.</summary>
public sealed class VideoStartGate(long generation, string videoId, double position)
{
    public long Generation { get; } = generation;
    public string VideoId { get; } = videoId;
    public double Position { get; } = position;
    private long? bufferedAt;
    private volatile bool ready;
    private volatile bool started;
    public bool Waiting => !started;
    public void FrameReady() => ready = true;
    public void Release() => started = true;

    // A failed source can already have delivered a poster frame. Discard it,
    // but never reset the original audio deadline when reopening the decoder.
    public bool RetryOpening()
    {
        ready = false;
        return !started;
    }

    public bool CanStart(long audioGeneration, long now)
    {
        if (audioGeneration != Generation || started) return true;
        bufferedAt ??= now;
        if (!ready && now - bufferedAt < 800) return false;
        started = true;
        return true;
    }
}
