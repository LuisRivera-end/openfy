using Microsoft.Graphics.Canvas;
using Openfy.Core;
using Windows.Graphics.Imaging;
using Windows.Media.Editing;
using Windows.Storage;
using Windows.Storage.Streams;

namespace Openfy.Windows.Services;

/// <summary>A failure that the shared form knows how to explain: format, open, large, detail or hidden.</summary>
internal sealed class SocialMediaException(string code) : Exception(code);

/// <summary>Opens a chosen picture, GIF or clip and encodes it with the limits of social/client/media.ts.</summary>
internal sealed class SocialMedia : IDisposable
{
    internal static readonly string[] Photos = [".jpg", ".jpeg", ".png", ".webp", ".gif", ".avif", ".heic", ".heif"];
    internal static readonly string[] Videos = [".mp4", ".mov", ".webm", ".ogv"];
    private const int MaxSide = 4096;
    private static readonly double[] Qualities = [.86, .70, .56, .42, .32, .22];

    internal StorageFile File { get; }
    internal bool Banner { get; }
    internal bool Video { get; }
    internal bool Animated { get; private set; }
    internal double Width { get; private set; }
    internal double Height { get; private set; }
    internal SoftwareBitmap? Still { get; private set; }
    private MediaComposition? movie;
    private BitmapDecoder? gif;
    private IRandomAccessStream? stream;
    private double seconds = 1;
    private readonly List<Frame> frames = [];
    private sealed record Frame(double X, double Y, double Width, double Height, int Disposal, int End);

    private SocialMedia(StorageFile file, bool banner)
    {
        (File, Banner) = (file, banner);
        Video = Videos.Contains(file.FileType.ToLowerInvariant());
    }

    internal static async Task<SocialMedia> OpenAsync(StorageFile file, bool banner)
    {
        var media = new SocialMedia(file, banner);
        if (!Photos.Contains(file.FileType.ToLowerInvariant()) && !(banner && media.Video) ||
            (await file.GetBasicPropertiesAsync()).Size > 65_000_000) throw new SocialMediaException("format");
        try
        {
            if (media.Video) await media.OpenVideoAsync();
            else await media.OpenPictureAsync();
            return media;
        }
        catch (Exception ex)
        {
            media.Dispose();
            if (ex is SocialMediaException) throw;
            throw new SocialMediaException("open");
        }
    }

    private async Task OpenVideoAsync()
    {
        var clip = await MediaClip.CreateFromFileAsync(File);
        var info = clip.GetVideoEncodingProperties();
        (Width, Height) = (info.Width, info.Height);
        if (Width < 1 || Height < 1) throw new SocialMediaException("open");
        if (Width * Height > 50e6) throw new SocialMediaException("large");
        seconds = Math.Min(6, Math.Max(.1, clip.OriginalDuration.TotalSeconds));
        movie = new MediaComposition { Clips = { clip } };
        Animated = true;
        Still = await ThumbnailAsync(0);
    }

    private async Task OpenPictureAsync()
    {
        stream = await File.OpenReadAsync();
        var decoder = await BitmapDecoder.CreateAsync(stream);
        bool moving = decoder.DecoderInformation?.CodecId == BitmapDecoder.GifDecoderId;
        (Width, Height) = (decoder.OrientedPixelWidth, decoder.OrientedPixelHeight);
        if (moving) await ReadGifAsync(decoder);
        if (Width * Height > (moving ? 12e6 : 50e6)) throw new SocialMediaException("large");
        if (moving)
        {
            gif = decoder;
            Animated = frames.Count > 1;
            using var canvas = new Composer(this);
            await canvas.SeekAsync(0);
            Still = canvas.Copy();
            return;
        }
        double shrink = Math.Min(1, MaxSide / Math.Max(decoder.PixelWidth, (double)decoder.PixelHeight));
        // Decode towards the display orientation of the photo.
        var transform = new BitmapTransform { InterpolationMode = BitmapInterpolationMode.Fant,
            ScaledWidth = (uint)Math.Max(1, Math.Round(decoder.PixelWidth * shrink)), ScaledHeight = (uint)Math.Max(1, Math.Round(decoder.PixelHeight * shrink)) };
        Still = await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied, transform,
            ExifOrientationMode.RespectExifOrientation, ColorManagementMode.ColorManageToSRgb);
    }

    private async Task ReadGifAsync(BitmapDecoder decoder)
    {
        static async Task<int> Number(BitmapPropertiesView view, string name, int other)
        {
            try { return (await view.GetPropertiesAsync([name])).TryGetValue(name, out var item) ? Convert.ToInt32(item.Value) : other; }
            catch { return other; }
        }
        Width = await Number(decoder.BitmapContainerProperties, "/logscrdesc/Width", (int)Width);
        Height = await Number(decoder.BitmapContainerProperties, "/logscrdesc/Height", (int)Height);
        int end = 0;
        double pixels = 0;
        for (uint i = 0; i < decoder.FrameCount && end < 6000; i++)
        {
            var frame = await decoder.GetFrameAsync(i);
            pixels += (double)frame.PixelWidth * frame.PixelHeight;
            if (i >= 300 || pixels > 160e6) throw new SocialMediaException("large");
            int delay = 10 * await Number(frame.BitmapProperties, "/grctlext/Delay", 0);
            end += delay < 20 ? 100 : delay;
            frames.Add(new(await Number(frame.BitmapProperties, "/imgdesc/Left", 0), await Number(frame.BitmapProperties, "/imgdesc/Top", 0),
                frame.PixelWidth, frame.PixelHeight, await Number(frame.BitmapProperties, "/grctlext/Disposal", 0), end));
        }
        if (frames.Count == 0) throw new SocialMediaException("open");
        seconds = Math.Min(6000, end) / 1000d;
    }

    private async Task<SoftwareBitmap> ThumbnailAsync(double at)
    {
        double shrink = Math.Min(1, 1920 / Math.Max(Width, Height));
        using var image = await movie!.GetThumbnailAsync(TimeSpan.FromSeconds(Math.Min(at, Math.Max(0, movie.Duration.TotalSeconds - .05))),
            (int)Math.Round(Width * shrink), (int)Math.Round(Height * shrink), VideoFramePrecision.NearestFrame);
        var decoder = await BitmapDecoder.CreateAsync(image);
        return await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
    }

    /// <summary>Builds each picture of a GIF over the earlier ones, with their offsets and disposal.</summary>
    private sealed class Composer(SocialMedia media) : IDisposable
    {
        private readonly CanvasRenderTarget surface = new(CanvasDevice.GetSharedDevice(), (float)media.Width, (float)media.Height, 96);
        private CanvasRenderTarget? restore;
        private Frame? previous;
        private int next;

        internal async Task SeekAsync(double milliseconds)
        {
            while (next < media.frames.Count && (previous == null || previous.End <= milliseconds))
            {
                if (previous is { Disposal: 2 }) Clear(previous);
                if (previous is { Disposal: 3 } && restore != null) surface.CopyPixelsFromBitmap(restore);
                var frame = media.frames[next];
                restore?.Dispose();
                restore = null;
                if (frame.Disposal == 3)
                {
                    restore = new(surface.Device, (float)media.Width, (float)media.Height, 96);
                    restore.CopyPixelsFromBitmap(surface);
                }
                var decoded = await media.gif!.GetFrameAsync((uint)next++);
                using var pixels = await decoded.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
                using var image = CanvasBitmap.CreateFromSoftwareBitmap(surface.Device, pixels);
                using (var drawing = surface.CreateDrawingSession()) drawing.DrawImage(image, (float)frame.X, (float)frame.Y);
                previous = frame;
            }
        }
        private void Clear(Frame frame)
        {
            using var drawing = surface.CreateDrawingSession();
            drawing.Blend = CanvasBlend.Copy;
            drawing.FillRectangle((float)frame.X, (float)frame.Y, (float)frame.Width, (float)frame.Height, Microsoft.UI.Colors.Transparent);
        }
        internal CanvasBitmap Surface => surface;
        internal SoftwareBitmap Copy() => SoftwareBitmap.CreateCopyFromBuffer(global::System.Runtime.InteropServices.WindowsRuntime.WindowsRuntimeBufferExtensions.AsBuffer(surface.GetPixelBytes()),
            BitmapPixelFormat.Bgra8, (int)surface.SizeInPixels.Width, (int)surface.SizeInPixels.Height, BitmapAlphaMode.Premultiplied);
        public void Dispose() { restore?.Dispose(); surface.Dispose(); }
    }

    internal async Task<object> EncodeAsync(SocialCrop crop, Func<bool> visible)
    {
        var device = CanvasDevice.GetSharedDevice();
        bool moving = Banner && Animated;
        int fps = moving ? 10 : 1, count = moving ? Math.Max(1, (int)Math.Ceiling(seconds * fps)) : 1;
        async Task<string> Frame(CanvasBitmap source, int size, int budget)
        {
            int height = Banner ? (int)Math.Round(size / 3d) : size;
            using var target = new CanvasRenderTarget(device, size, height, 96);
            using (var drawing = target.CreateDrawingSession())
            {
                drawing.Clear(Microsoft.UI.Colors.Black);
                var box = crop.Place(Width, Height, size, height);
                drawing.DrawImage(source, new global::Windows.Foundation.Rect(box.X, box.Y, box.Width, box.Height), source.Bounds, 1,
                    CanvasImageInterpolation.HighQualityCubic);
            }
            var pixels = target.GetPixelBytes();
            foreach (double quality in Qualities)
            {
                using var output = new InMemoryRandomAccessStream();
                var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.JpegEncoderId, output,
                    [new("ImageQuality", new BitmapTypedValue((float)quality, global::Windows.Foundation.PropertyType.Single))]);
                encoder.SetPixelData(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, (uint)size, (uint)height, 96, 96, pixels);
                await encoder.FlushAsync();
                if (output.Size > (ulong)budget) continue;
                var bytes = new byte[output.Size];
                using var reader = new DataReader(output.GetInputStreamAt(0));
                await reader.LoadAsync((uint)output.Size);
                reader.ReadBytes(bytes);
                return Convert.ToBase64String(bytes);
            }
            throw new SocialMediaException("detail");
        }
        try
        {
            using var composer = gif != null && moving ? new Composer(this) : null;
            var parts = new List<string>();
            string? poster = null;
            for (int i = 0; i < count; i++)
            {
                if (moving && !visible()) throw new SocialMediaException("hidden");
                CanvasBitmap? owned = null;
                try
                {
                    CanvasBitmap source;
                    if (composer != null)
                    {
                        await composer.SeekAsync(i * 1000d / fps);
                        source = composer.Surface;
                    }
                    else
                    {
                        using var frame = i == 0 ? null : await ThumbnailAsync(i / (double)fps);
                        source = owned = CanvasBitmap.CreateFromSoftwareBitmap(device, frame ?? Still!);
                    }
                    if (i == 0 && Banner) poster = await Frame(source, 600, 79_000);
                    parts.Add(await Frame(source, moving ? 480 : Banner ? 1200 : 256, Banner ? Math.Min(160_000, 895_000 / count) : 34_000));
                }
                finally { owned?.Dispose(); }
            }
            return new { parts, poster, fps };
        }
        catch (Exception ex) when (ex is not SocialMediaException) { throw new SocialMediaException("open"); }
    }

    public void Dispose()
    {
        Still?.Dispose();
        Still = null;
        stream?.Dispose();
        movie = null;
        gif = null;
    }
}
