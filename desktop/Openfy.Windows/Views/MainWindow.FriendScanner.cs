using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Openfy.Core;
using Openfy.Windows.Services;
using Windows.Graphics.Imaging;
using Windows.Media.Capture;
using Windows.Media.Capture.Frames;
using Windows.Storage;
using Windows.Storage.Pickers;

namespace Openfy.Windows.Views;

/// <summary>Reads an invitation with the camera or from a picture. The Node process of Openfy decodes it, so nothing leaves this computer.</summary>
public sealed partial class MainWindow
{
    private Action? closeScanner;
    private string decodeId = "";
    private TaskCompletionSource<string>? decoding;

    private async Task<string> DecodeCodeAsync(byte[] grey, int width, int height)
    {
        decoding?.TrySetResult("");
        decodeId = Guid.NewGuid().ToString("N");
        var waiting = decoding = new(TaskCreationOptions.RunContinuationsAsynchronously);
        PostSocial(new { action = "decode", id = decodeId, width, height, data = Convert.ToBase64String(grey) });
        try { return await waiting.Task.WaitAsync(TimeSpan.FromSeconds(8)); }
        catch (TimeoutException) { return ""; }
    }

    private static (byte[] Grey, int Width, int Height) Grey(SoftwareBitmap bitmap, int limit)
    {
        int width = bitmap.PixelWidth, height = bitmap.PixelHeight;
        var pixels = new byte[width * height * 4];
        bitmap.CopyToBuffer(pixels.AsBuffer());
        double ratio = Math.Max(1, Math.Max(width, height) / (double)limit);
        int w = Math.Clamp((int)(width / ratio), 1, limit), h = Math.Clamp((int)(height / ratio), 1, limit);
        var grey = new byte[w * h];
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++)
            {
                int i = (Math.Min(height - 1, (int)((y + .5) * ratio)) * width + Math.Min(width - 1, (int)((x + .5) * ratio))) * 4;
                grey[y * w + x] = (byte)((pixels[i] * 29 + pixels[i + 1] * 150 + pixels[i + 2] * 77) >> 8);
            }
        return (grey, w, h);
    }

    private async Task<string> DecodePictureAsync(StorageFile file)
    {
        using var input = await file.OpenReadAsync();
        var decoder = await BitmapDecoder.CreateAsync(input);
        double ratio = Math.Min(1, 1400d / Math.Max(decoder.PixelWidth, decoder.PixelHeight));
        var transform = new BitmapTransform { InterpolationMode = BitmapInterpolationMode.Fant,
            ScaledWidth = (uint)Math.Max(1, decoder.PixelWidth * ratio), ScaledHeight = (uint)Math.Max(1, decoder.PixelHeight * ratio) };
        using var bitmap = await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied, transform,
            ExifOrientationMode.IgnoreExifOrientation, ColorManagementMode.DoNotColorManage);
        var (grey, width, height) = Grey(bitmap, 1400);
        return await DecodeCodeAsync(grey, width, height);
    }

    private async Task ScanInvitationAsync()
    {
        if (closeScanner != null || root.XamlRoot == null) return;
        int visit = socialVisit;
        bool closed = false, drawing = false, reading = false;
        long next = 0;
        MediaCapture? camera = null;
        MediaFrameReader? frames = null;
        var source = new SoftwareBitmapSource();
        var picture = new Image { Source = source, Stretch = Stretch.UniformToFill };
        AutomationProperties.SetName(picture, "Vista de la cámara");
        var preview = new Border { Child = picture, Height = 270, CornerRadius = new(Ui.IsMinimal ? 4 : 14), Background = Ui.Brush("#000000"), Visibility = Visibility.Collapsed };
        var hint = Ui.Text("La imagen se procesa solo en este equipo. Abre la cámara o elige una imagen con el QR de Amigos.", 14);
        hint.TextWrapping = TextWrapping.Wrap;
        AutomationProperties.SetLiveSetting(hint, AutomationLiveSetting.Polite);
        Button start = null!;
        ContentDialog dialog = null!;
        start = Ui.Button("Abrir cámara", () => _ = OpenAsync());
        var file = Ui.Button("Leer imagen QR", () => _ = PickAsync());
        AutomationProperties.SetAutomationId(start, "friends.scan.camera");
        AutomationProperties.SetAutomationId(file, "friends.scan.file");
        dialog = new ContentDialog { XamlRoot = root.XamlRoot, RequestedTheme = root.RequestedTheme, Title = Ui.Heading("Escanear invitación", 20), CloseButtonText = "Cerrar lector",
            Content = new StackPanel { Spacing = 14, Width = Math.Clamp(root.ActualWidth - 120, 280, 420), Children = { preview, hint,
                new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { start, file } } } } };
        AutomationProperties.SetName(dialog, "Escanear invitación");
        ClayVisuals.StyleDialog(dialog);

        async Task StopAsync()
        {
            var (reader, capture) = (frames, camera);
            (frames, camera) = (null, null);
            preview.Visibility = Visibility.Collapsed;
            start.Visibility = Visibility.Visible;
            if (reader != null)
            {
                reader.FrameArrived -= Arrived;
                try { await reader.StopAsync(); } catch (Exception) { /* The camera was unplugged. */ }
                reader.Dispose();
            }
            capture?.Dispose();
        }
        async Task FinishAsync(string value)
        {
            if (closed) return;
            await StopAsync();
            if (!SocialContract.Invite(value.Trim())) { hint.Text = "Ese QR no es una invitación de Amigos. Los de sincronización se abren en Ajustes."; return; }
            dialog.Hide();
            PostSocial(new { action = "scan", value = value.Trim(), visit });
        }
        async Task OpenAsync()
        {
            if (closed || camera != null) return;
            hint.Text = "Apunta al QR de Amigos. La imagen se procesa solo en este equipo.";
            start.Visibility = Visibility.Collapsed;
            var capture = camera = new MediaCapture();
            try
            {
                await capture.InitializeAsync(new MediaCaptureInitializationSettings { StreamingCaptureMode = StreamingCaptureMode.Video, MemoryPreference = MediaCaptureMemoryPreference.Cpu });
                var color = capture.FrameSources.Values.Where(x => x.Info.SourceKind == MediaFrameSourceKind.Color)
                    .OrderByDescending(x => x.Info.MediaStreamType == MediaStreamType.VideoPreview).FirstOrDefault() ?? throw new InvalidOperationException();
                var reader = await capture.CreateFrameReaderAsync(color, global::Windows.Media.MediaProperties.MediaEncodingSubtypes.Bgra8);
                if (closed || camera != capture) { reader.Dispose(); capture.Dispose(); return; }
                frames = reader;
                reader.FrameArrived += Arrived;
                capture.Failed += (_, _) => DispatcherQueue.TryEnqueue(() => { if (camera == capture) { _ = StopAsync(); hint.Text = "La cámara se desconectó. Puedes intentarlo de nuevo."; } });
                if (await reader.StartAsync() != MediaFrameReaderStartStatus.Success) throw new InvalidOperationException();
                preview.Visibility = Visibility.Visible;
            }
            catch (Exception)
            {
                if (camera != capture) return;
                await StopAsync();
                hint.Text = "No se pudo abrir la cámara. Revisa el permiso, elige una imagen o pega el código.";
            }
        }
        void Arrived(MediaFrameReader reader, MediaFrameArrivedEventArgs args)
        {
            if (drawing) return;
            SoftwareBitmap? shown = null;
            try
            {
                using var frame = reader.TryAcquireLatestFrame();
                if (frame?.VideoMediaFrame?.SoftwareBitmap is not { } raw) return;
                shown = SoftwareBitmap.Convert(raw, BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
                raw.Dispose();
            }
            catch (Exception) { return; }
            (byte[], int, int)? sample = null;
            if (!reading && Environment.TickCount64 >= next)
            {
                reading = true;
                sample = Grey(shown, 640);
            }
            drawing = true;
            if (!DispatcherQueue.TryEnqueue(async () =>
            {
                try
                {
                    if (frames != reader) { reading = false; return; }
                    if (sample is { } grey) _ = ReadAsync(reader, grey);
                    await source.SetBitmapAsync(shown);
                }
                catch (Exception) { /* A frame that arrives while the dialog closes. */ }
                finally { shown.Dispose(); drawing = false; }
            })) shown.Dispose();
        }
        async Task ReadAsync(MediaFrameReader reader, (byte[] Grey, int Width, int Height) sample)
        {
            try
            {
                var value = await DecodeCodeAsync(sample.Grey, sample.Width, sample.Height);
                if (value.Length > 0 && frames == reader) await FinishAsync(value);
            }
            finally { next = Environment.TickCount64 + 240; reading = false; }
        }
        async Task PickAsync()
        {
            await StopAsync();
            try
            {
                var picker = new FileOpenPicker { SuggestedStartLocation = PickerLocationId.PicturesLibrary };
                foreach (var type in new[] { ".png", ".jpg", ".jpeg", ".webp" }) picker.FileTypeFilter.Add(type);
                WinRT.Interop.InitializeWithWindow.Initialize(picker, WindowsIntegration.Handle(this));
                if (await picker.PickSingleFileAsync() is not { } chosen || closed) return;
                if ((await chosen.GetBasicPropertiesAsync()).Size > 10_000_000) { hint.Text = "Elige un PNG, JPEG o WebP de hasta 10 MB."; return; }
                var value = await DecodePictureAsync(chosen);
                if (value.Length > 0) await FinishAsync(value);
                else hint.Text = "No se encontró un QR. Prueba con otra imagen.";
            }
            catch (Exception) { if (!closed) hint.Text = "No se pudo leer la imagen de la invitación."; }
        }

        closeScanner = dialog.Hide;
        try { await dialog.ShowAsync(); }
        catch (Exception) { /* Another dialog of the app is open. */ }
        finally
        {
            closed = true;
            closeScanner = null;
            await StopAsync();
            source.Dispose();
        }
    }
}
