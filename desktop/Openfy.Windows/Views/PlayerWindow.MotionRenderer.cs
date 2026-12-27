using System.Threading.Channels;
using Microsoft.Graphics.Canvas;
using Microsoft.UI.Dispatching;
using MediaPlayer = global::Windows.Media.Playback.MediaPlayer;
using MediaPlayerFailedEventArgs = global::Windows.Media.Playback.MediaPlayerFailedEventArgs;
using MediaSource = global::Windows.Media.Core.MediaSource;

namespace Openfy.Windows.Views;

public sealed partial class PlayerWindow
{
    private sealed record MotionSize(float Width, float Height, float Dpi, float Radius);

    // One owner per video. XAML only attaches the swap chain and publishes desired state.
    // The decoder never waits for drawing, and closing the window never joins this worker.
    private sealed class MotionRenderer(PlayerWindow owner, DispatcherQueue dispatcher, Uri uri)
    {
        private readonly Channel<bool> wake = Channel.CreateBounded<bool>(new BoundedChannelOptions(1) {
            SingleReader = true, FullMode = BoundedChannelFullMode.DropWrite
        });
        private volatile MotionSize? size;
        private volatile bool playing, attached, stopped;
        private int pending;
        private long busySince;
        private CanvasRenderTarget? frame;
        private CanvasSwapChain? chain;
        internal bool Stalled(long now)
        {
            long start = Volatile.Read(ref busySince);
            return start != 0 && now - start >= 3000;
        }

        internal void Resize(MotionSize next) { size = next; wake.Writer.TryWrite(true); }
        internal void Play(bool next)
        {
            if (playing == next) return;
            playing = next;
            wake.Writer.TryWrite(true);
        }
        internal void Stop()
        {
            stopped = true;
            wake.Writer.TryComplete();
        }

        private void OnFrame(MediaPlayer sender, object args)
        {
            if (stopped) return;
            Interlocked.Increment(ref owner.motionDelivered);
            if (Interlocked.Exchange(ref pending, 1) != 0) Interlocked.Increment(ref owner.motionDropped);
            wake.Writer.TryWrite(true);
        }

        private void OnFailed(MediaPlayer sender, MediaPlayerFailedEventArgs args) =>
            Fail(args.ExtendedErrorCode ?? new InvalidOperationException(args.ErrorMessage));

        private void Fail(Exception error)
        {
            if (!dispatcher.TryEnqueue(() => owner.FailRenderer(this, error))) Stop();
        }

        internal void Start() => _ = Task.Run(RunAsync);

        private async Task RunAsync()
        {
            try {
                Volatile.Write(ref busySince, Environment.TickCount64);
                using var device = new CanvasDevice();
                using var source = MediaSource.CreateFromUri(uri);
                using var player = new MediaPlayer { IsLoopingEnabled = true, IsMuted = true, AutoPlay = false, IsVideoFrameServerEnabled = true };
                player.CommandManager.IsEnabled = false;
                player.VideoFrameAvailable += OnFrame;
                player.MediaFailed += OnFailed;
                try {
                    player.Source = source;
                    bool running = false, revealed = false;
                    MotionSize? drawn = null;
                    while (!stopped) {
                        Volatile.Write(ref busySince, 0);
                        if (!await wake.Reader.WaitToReadAsync().ConfigureAwait(false) || stopped) break;
                        wake.Reader.TryRead(out _);
                        Volatile.Write(ref busySince, Environment.TickCount64);
                        if (size is not { } target) continue;
                        if (chain == null) {
                            chain = new CanvasSwapChain(device, target.Width, target.Height, target.Dpi);
                            if (!dispatcher.TryEnqueue(() => {
                                if (stopped || owner.motionRenderer != this || owner.motionPanel == null) return;
                                try {
                                    owner.motionPanel.SwapChain = chain;
                                    attached = true;
                                    wake.Writer.TryWrite(true);
                                } catch (Exception error) { owner.FailRenderer(this, error); }
                            })) break;
                        }
                        if (!attached) continue;
                        bool play = playing;
                        if (running != play) {
                            if (play) player.Play(); else player.Pause();
                            running = play;
                        }
                        bool copy = running && Interlocked.Exchange(ref pending, 0) != 0;
                        if (!copy && (frame == null || drawn == target)) continue;
                        if (copy) {
                            var session = player.PlaybackSession;
                            uint width = session.NaturalVideoWidth, height = session.NaturalVideoHeight;
                            if (width == 0 || height == 0) continue;
                            if (frame == null || frame.SizeInPixels.Width != width || frame.SizeInPixels.Height != height) {
                                frame?.Dispose();
                                frame = new CanvasRenderTarget(device, width, height, 96, global::Windows.Graphics.DirectX.DirectXPixelFormat.B8G8R8A8UIntNormalized, CanvasAlphaMode.Ignore);
                            }
                            if (App.CheckRun) Interlocked.Exchange(ref StallForCheck, null)?.Invoke();
                            if (stopped) break;
                            player.CopyFrameToVideoSurface(frame);
                        }
                        if (stopped || frame == null) continue;
                        if (drawn != target && (chain.Size.Width != target.Width || chain.Size.Height != target.Height || chain.Dpi != target.Dpi))
                            chain.ResizeBuffers(target.Width, target.Height, target.Dpi);
                        using (var drawing = chain.CreateDrawingSession(Microsoft.UI.Colors.Transparent))
                            DrawMotionFrame(frame, drawing, new(0, 0, chain.Size.Width, chain.Size.Height), target.Radius);
                        chain.Present(0);
                        drawn = target;
                        if (!copy || stopped) continue;
                        Interlocked.Increment(ref owner.motionFramesDrawn);
                        Interlocked.Increment(ref owner.motionPresented);
                        if (!revealed) revealed = dispatcher.TryEnqueue(() => {
                            if (!stopped && owner.motionRenderer == this && owner.motionPanel != null && owner.motionUrl != null)
                                owner.RevealMotion(owner.motionPanel);
                        });
                    }
                } catch (Exception error) when (!stopped) {
                    // Detach in XAML before disposing a failed chain. No synchronous round trip to the UI.
                    Fail(error);
                    while (await wake.Reader.WaitToReadAsync().ConfigureAwait(false)) wake.Reader.TryRead(out _);
                } finally {
                    player.VideoFrameAvailable -= OnFrame;
                    player.MediaFailed -= OnFailed;
                    try { player.Source = null; }
                    finally { frame?.Dispose(); chain?.Dispose(); }
                }
            } catch (Exception error) {
                if (!stopped) Fail(error);
            }
        }

        internal Action? StallForCheck;
    }
}
