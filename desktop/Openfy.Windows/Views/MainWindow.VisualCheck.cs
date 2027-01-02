using System.Runtime.InteropServices.WindowsRuntime;
using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.Graphics.Canvas;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Automation.Provider;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Openfy.Core;
using Openfy.Windows.Services;
using Windows.Graphics.Capture;
using Windows.Graphics.DirectX;
using Windows.Graphics.Imaging;
using Windows.Storage;
using Color = global::Windows.UI.Color;
using Rectangle = Microsoft.UI.Xaml.Shapes.Rectangle;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private async Task<global::Windows.Graphics.SizeInt32?> SaveWindowFrameAsync(string path)
    {
        root.UpdateLayout();
        var hwnd = WindowsIntegration.Handle(this);
        if (!GraphicsCaptureSession.IsSupported() || hwnd == IntPtr.Zero) return null;
        try
        {
            var item = CaptureItemForWindow(hwnd);
            if (item.Size.Width <= 0 || item.Size.Height <= 0) return null;
            var device = CanvasDevice.GetSharedDevice();
            using var frames = Direct3D11CaptureFramePool.CreateFreeThreaded(device,
                DirectXPixelFormat.B8G8R8A8UIntNormalized, 1, item.Size);
            using var session = frames.CreateCaptureSession(item);
            session.IsCursorCaptureEnabled = false;
            session.StartCapture();
            var deadline = Environment.TickCount64 + 5000;
            while (Environment.TickCount64 < deadline)
            {
                using var frame = frames.TryGetNextFrame();
                if (frame != null)
                {
                    using var bitmap = CanvasBitmap.CreateFromDirect3D11Surface(device, frame.Surface);
                    await bitmap.SaveAsync(path, CanvasBitmapFileFormat.Png);
                    return frame.ContentSize;
                }
                await Task.Delay(50);
            }
            throw new TimeoutException("No se recibió un fotograma de la ventana compuesta.");
        }
        catch (Exception ex) when (ex is ArgumentException or COMException or InvalidOperationException) { }
        return null;
    }

    private static readonly int? VisualCheckGreetingHour = Environment.GetCommandLineArgs().Contains("--visual-check") ? 9 : null;

    // Opt-in component rendering for isolated desktop QA; never reads the desktop.
    public async Task VisualCheckAsync(string directory)
    {
        directory = Path.GetFullPath(directory); Directory.CreateDirectory(directory);
        var arguments = Environment.GetCommandLineArgs();
        var steps = new Dictionary<string, object>();
        void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
        void CheckPlaybackBrushes(bool glass)
        {
            if (Ui.IsClay)
            {
                Require(IsOpaqueClayBrush(playerPill.Background) && IsOpaqueClayBrush(sidePanel.Background) &&
                    IsOpaqueClayBrush(sidebarShell?.Background), "Las superficies de Clay deben seguir opacas en cada opción de transparencia.");
                return;
            }
            bool expectGlass = glass && Ui.IsLiquid;
            Require(expectGlass
                ? playerPill.Background is GlassBrush && sidePanel.Background is GlassBrush
                : playerPill.Background is SolidColorBrush && sidePanel.Background is SolidColorBrush,
                "El fondo del reproductor o del panel no coincide con la opción de transparencia.");
            if (!Ui.IsLiquid)
                Require(sidebarShell?.Background is SolidColorBrush, "La barra lateral en tema opaco debe usar SolidColorBrush.");
        }
        void SetTransparency(string mode, bool glass)
        {
            model.Settings.Transparency = mode;
            UpdatePlaybackTransparency();
            CheckPlaybackBrushes(glass);
        }
        async Task SelectTransparency(string mode, bool glass)
        {
            int operations = model.Operations;
            var chip = Elements(catalog).OfType<Button>()
                .Single(button => AutomationProperties.GetAutomationId(button) == "transparency-choice-" + mode);
            var peer = FrameworkElementAutomationPeer.CreatePeerForElement(chip);
            var invoke = peer?.GetPattern(PatternInterface.Invoke) as IInvokeProvider;
            Require(invoke != null, $"El chip de transparencia '{mode}' no expone Invoke.");
            invoke!.Invoke();
            Require(model.Settings.Transparency == mode, "El selector no aplicó la opción de transparencia.");
            CheckPlaybackBrushes(glass);
            for (int attempt = 0; attempt < 40 && model.Operations > operations; attempt++)
                await Task.Delay(50);
            Require(string.IsNullOrEmpty(model.Error), model.Error);
            Require((await model.Store.ReadAsync<DesktopSettings>("settings"))?.Transparency == mode,
                "No se guardó la opción de transparencia.");
        }

        async Task CheckClayKeyboardFocus(Button button, string name)
        {
            Require(button.FocusVisualPrimaryThickness.Left == 2 && button.FocusVisualMargin.Left == -5,
                $"El anillo de foco de {name} tiene un grosor o separación incorrectos.");
            if (button is ClayVisuals.ClayChoice choice)
            {
                var peer = Microsoft.UI.Xaml.Automation.Peers.FrameworkElementAutomationPeer.CreatePeerForElement(choice);
                Require(peer?.GetPattern(Microsoft.UI.Xaml.Automation.Peers.PatternInterface.SelectionItem) is
                    Microsoft.UI.Xaml.Automation.Provider.ISelectionItemProvider { IsSelected: true, SelectionContainer: not null },
                    $"Falta la selección persistente de {name} en UI Automation.");
            }
            button.StartBringIntoView(new BringIntoViewOptions { AnimationDesired = false, VerticalAlignmentRatio = .25 });
            Require(button.Focus(FocusState.Keyboard), $"No se pudo enfocar {name} con el teclado.");
            await CaptureComposedWindow(name);
            search.Focus(FocusState.Programmatic);
        }

        async Task CheckTrackRim(Slider slider, Rectangle track, string name)
        {
            var bitmap = new RenderTargetBitmap();
            await bitmap.RenderAsync(slider);
            var pixels = (await bitmap.GetPixelsAsync()).ToArray();
            var bounds = track.TransformToVisual(slider).TransformBounds(new(0, 0, track.ActualWidth, track.ActualHeight));
            Require(bounds.Height == PlayerControls.WellTrackHeight && bitmap.PixelWidth > 0 && bitmap.PixelHeight > 0,
                $"La pista de {name} no conserva su altura completa.");
            double scaleX = bitmap.PixelWidth / slider.ActualWidth, scaleY = bitmap.PixelHeight / slider.ActualHeight;
            int x = (int)((bounds.Left + .65 * bounds.Width) * scaleX);
            Color Sample(int y)
            {
                int index = (y * bitmap.PixelWidth + x) * 4;
                return Color.FromArgb(pixels[index + 3], pixels[index + 2], pixels[index + 1], pixels[index]);
            }
            var well = Sample((int)((bounds.Top + bounds.Height / 2) * scaleY));
            var expectedWell = ArtistThemes.Color(ClayVisuals.EffectiveTokens(AlbumSurfacePage || ArtistSurfacePage).Well);
            Require(well.A == 255 && Math.Abs(well.R - expectedWell.R) <= 3 && Math.Abs(well.G - expectedWell.G) <= 3 &&
                Math.Abs(well.B - expectedWell.B) <= 3, $"El píxel central de {name} es {well}, se esperaba {expectedWell}.");
            double RimContrast(double edge, bool upper)
            {
                int first = (int)Math.Floor(edge * scaleY);
                int last = (int)Math.Ceiling((edge + (upper ? ClayVisuals.Rim : -ClayVisuals.Rim)) * scaleY);
                return Enumerable.Range(Math.Min(first, last), Math.Abs(first - last) + 1)
                    .Where(y => y >= 0 && y < bitmap.PixelHeight).Select(Sample).Where(color => color.A == 255)
                    .Select(color => Contrast(color, well)).DefaultIfEmpty(0).Max();
            }
            double top = RimContrast(bounds.Top, upper: true), bottom = RimContrast(bounds.Bottom, upper: false);
            steps[name + "-rim"] = new { top, bottom, well = well.ToString(), height = bounds.Height };
            Require(Math.Min(top, bottom) >= 3, $"El canto de {name} debe alcanzar 3:1 frente al hueco (arriba {top:0.00}, abajo {bottom:0.00}).");
        }

        static double Contrast(Color a, Color b)
        {
            static double Linear(byte channel)
            {
                double srgb = channel / 255.0;
                return srgb <= .04045 ? srgb / 12.92 : Math.Pow((srgb + .055) / 1.055, 2.4);
            }
            static double Luminance(Color color) => .2126 * Linear(color.R) + .7152 * Linear(color.G) + .0722 * Linear(color.B);
            double left = Luminance(a), right = Luminance(b);
            return (Math.Max(left, right) + .05) / (Math.Min(left, right) + .05);
        }

        async Task CheckShadowRecycling()
        {
            var host = new Grid { Width = 24, Height = 24, Opacity = 0, IsHitTestVisible = false };
            var targets = Enumerable.Range(0, ClayShadowBudget.Capacity + 1)
                .Select(_ => new Border { Width = 24, Height = 24 }).ToArray();
            foreach (var target in targets) host.Children.Add(ClayVisuals.WrapCardWithShadow(target, isChrome: true));
            root.Children.Add(host);
            try
            {
                await Task.Delay(100);
                var leased = targets.First(ClayVisuals.HasDropShadow);
                var starved = targets.Where(target => !ClayVisuals.HasDropShadow(target)).ToArray();
                Require(ClayVisuals.ActiveDropShadowCount == ClayShadowBudget.Capacity && starved.Length > 0,
                    "La revisión no saturó el presupuesto de sombras.");
                leased.Visibility = Visibility.Collapsed;
                for (int attempt = 0; attempt < 20 && !starved.Any(ClayVisuals.HasDropShadow); attempt++)
                    await Task.Delay(25);
                Require(!ClayVisuals.HasDropShadow(leased) && starved.Count(ClayVisuals.HasDropShadow) == 1 &&
                    ClayVisuals.ActiveDropShadowCount == ClayShadowBudget.Capacity,
                    "La ranura liberada no pasó a una superficie que tenía el canto de respaldo.");
                steps["shadow-recycling"] = true;
            }
            finally
            {
                Ui.ReleaseTree(host);
                root.Children.Remove(host);
            }
        }

        Task Capture(string name) => CaptureElement(name, root);
        async Task CaptureElement(string name, UIElement element)
        {
            await Task.Delay(450);
            if (frameTintAnimating) EndFrameTint();
            root.UpdateLayout();
            // Let the compositor finish the first acrylic frame after navigation or queue expansion.
            if (name is "07-album" or "08-favorites" or "10-queue" or "10-queue-tinted") await Task.Delay(300);
            var bitmap = new RenderTargetBitmap();
            // RenderTargetBitmap can sample an in-flight native acrylic transition even when
            // Windows disables transparency. Use the sidebar's own fallback brush in that capture.
            var acrylicSidebar = element == root && !transparencySettings.AdvancedEffectsEnabled
                ? sidebarShell?.Background as AcrylicBrush : null;
            if (acrylicSidebar != null) sidebarShell!.Background = sidebarSolid;
            try { await bitmap.RenderAsync(element); }
            finally { if (acrylicSidebar != null) sidebarShell!.Background = acrylicSidebar; }
            var pixels = (await bitmap.GetPixelsAsync()).ToArray();
            var folder = await StorageFolder.GetFolderFromPathAsync(directory);
            var file = await folder.CreateFileAsync(name + ".png", CreationCollisionOption.ReplaceExisting);
            using var stream = await file.OpenAsync(FileAccessMode.ReadWrite);
            var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId, stream);
            encoder.SetPixelData(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied, (uint)bitmap.PixelWidth, (uint)bitmap.PixelHeight, 96, 96, pixels); await encoder.FlushAsync();
            Require(bitmap.PixelWidth > 0 && bitmap.PixelHeight > 0, "La vista no produjo píxeles.");
            steps[name] = new { width = bitmap.PixelWidth, height = bitmap.PixelHeight, page = model.Page, songs = model.Songs.Count };
        }
        async Task CaptureComposedWindow(string name, int settleDelayMs = 450)
        {
            if (settleDelayMs > 0) await Task.Delay(settleDelayMs);
            // RenderTargetBitmap omits backdrop effects. Capture only this window after composition.
            if (await SaveWindowFrameAsync(Path.Combine(directory, name + ".png")) is { } size)
                steps[name] = new { width = size.Width, height = size.Height,
                    page = model.Page, mode = model.Settings.Transparency, transparencySettings.AdvancedEffectsEnabled,
                    tint = playbackFallback.Color.ToString() };
            else await CaptureElement(name, root);
        }

        static IEnumerable<FrameworkElement> Elements(DependencyObject element)
        {
            if (element is FrameworkElement view) yield return view;
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(element); i++)
                foreach (var child in Elements(VisualTreeHelper.GetChild(element, i))) yield return child;
        }
        static void Invoke(Button button) => ((IInvokeProvider)new ButtonAutomationPeer(button)
            .GetPattern(PatternInterface.Invoke)).Invoke();

        void CheckArtistBackdrop()
        {
            var stops = (pageWash?.Background as LinearGradientBrush)?.GradientStops;
            Require(CurrentArtistTheme is { } palette && stops != null
                && stops.Count == 4 && stops[0].Offset == 0 && stops[0].Color == ArtistThemes.Color(palette.Base)
                && Math.Abs(stops[1].Offset - ArtistTheme.BaseEnd) < 1e-6 && stops[1].Color == stops[0].Color
                && Math.Abs(stops[2].Offset - ArtistTheme.SecondaryPosition) < 1e-6 && stops[2].Color == ArtistThemes.Color(palette.Secondary)
                && stops[3].Offset == 1 && stops[3].Color == ArtistThemes.Color(palette.Deep),
                "El degradado del artista no conserva los tres tonos en el área visible.");
        }

        async Task CheckArtistLayout(string slug)
        {
            var buttons = Elements(catalog).OfType<Button>();
            var info = buttons.FirstOrDefault(button => AutomationProperties.GetName(button) == $"Acerca de {model.Heading}");
            Require((info != null) == !string.IsNullOrWhiteSpace(model.Description), "El botón de información no coincide con la biografía.");
            Require(!Elements(catalogTail).OfType<TextBlock>().Any(text => text.Text == "Acerca de"), "La biografía sigue en la página.");
            CheckArtistBackdrop();
            if (info != null)
            {
                Invoke(info);
                await Task.Delay(450);
                var dialogElements = VisualTreeHelper.GetOpenPopupsForXamlRoot(root.XamlRoot)
                    .SelectMany(popup => popup.Child is { } child ? Elements(child) : []).ToArray();
                var deepColor = ArtistThemes.Color((artistTheme ?? PendingArtistTheme).Deep);
                var expectedClose = Ui.IsClay ? ArtistThemes.Color(ClayVisuals.EffectivePalette(true).Text) : frameWhite.Color;
                var dialog = dialogElements.OfType<Border>().FirstOrDefault(view => view.Name == "BackgroundElement"
                    && (view.Background is SolidColorBrush brush && brush.Color == deepColor
                        || view.Background is LinearGradientBrush gradient && gradient.GradientStops.Any(stop => stop.Color == deepColor)));
                var close = dialogElements.OfType<Button>().FirstOrDefault(button => button.Name == "CloseButton");
                Require(dialog != null && close != null, $"Falta el diálogo de artista con su color profundo {deepColor} ({dialogElements.Length} elementos).");
                Require(close!.Foreground is SolidColorBrush ink && (ink.Color == expectedClose || ink.Color == frameWhite.Color), "El botón Cerrar no usa la tinta esperada.");
                Require(dialogElements.OfType<TextBlock>().Any(text => text.Text == model.Description), "El diálogo no muestra la biografía completa.");
                await CaptureElement(slug + "-about", dialog!);
                Invoke(close);
                await Task.Delay(250);
                Require(ReferenceEquals(FocusManager.GetFocusedElement(root.XamlRoot), info), "El diálogo no devolvió el foco al botón de información.");
            }
            if (Elements(catalog).FirstOrDefault(view => AutomationProperties.GetAutomationId(view) == "ArtistLatestReleaseCover") is { } cover)
            {
                var overview = Elements(catalog).OfType<Grid>().FirstOrDefault(g => AutomationProperties.GetAutomationId(g) == "ArtistOverviewGrid");
                Require(overview != null && cover.ActualWidth == 112 && trackSection.Visibility == Visibility.Collapsed,
                    $"El bloque editorial de artista no está bien distribuido en vista ancha (portada={cover.ActualWidth}).");
                if (Ui.IsClay)
                {
                    Button? latestButton = null;
                    for (DependencyObject? p = VisualTreeHelper.GetParent(cover); p != null; p = VisualTreeHelper.GetParent(p))
                        if (p is Button b) { latestButton = b; break; }
                    Require(latestButton != null && latestButton.CornerRadius.TopLeft == ClayVisuals.ContainerRadius,
                        $"La tarjeta de último lanzamiento Clay no mantiene el radio {ClayVisuals.ContainerRadius} (actual={latestButton?.CornerRadius.TopLeft}).");
                    Require(cover is Border coverBorder && coverBorder.CornerRadius.TopLeft == ClayVisuals.ContainerRadius - 12,
                        $"La portada ancha de último lanzamiento Clay debe tener radio concéntrico {ClayVisuals.ContainerRadius - 12}.");
                }
                AppWindow.Resize(WindowsIntegration.Scaled(this, 860, 850));
                await Task.Delay(450);
                Require(cover.ActualWidth == 72,
                    $"El último lanzamiento compacto no mide 72 px (portada={cover.ActualWidth}, ancho de página={pageScroll.ActualWidth}).");
                if (Ui.IsClay)
                    Require(cover is Border compactCover && compactCover.CornerRadius.TopLeft == ClayVisuals.ContainerRadius - 12,
                        $"La portada compacta de último lanzamiento Clay debe mantener radio concéntrico {ClayVisuals.ContainerRadius - 12}.");
                double offset = cover.TransformToVisual(pagePanel).TransformPoint(new(0, 0)).Y;
                pageScroll.ChangeView(null, Math.Max(0, offset - 200), null, true);
                await Capture(slug + "-compact-release");
                AppWindow.Resize(WindowsIntegration.Scaled(this, 1360, 940));
                pageScroll.ChangeView(null, 0, null, true);
                await Task.Delay(450);
            }
            if (Ui.IsClay)
            {
                foreach (var shelf in Elements(catalogTail).OfType<StackPanel>())
                {
                    string shelfName = AutomationProperties.GetName(shelf);
                    if (shelfName is not ("Álbumes" or "Singles y EPs" or "Fans también escuchan")) continue;
                    var rowPanel = shelf.Children.OfType<ScrollViewer>().FirstOrDefault()?.Content as Panel;
                    if (rowPanel == null) continue;
                    foreach (var cardHost in rowPanel.Children.OfType<FrameworkElement>())
                    {
                        var cardButton = cardHost as Button ?? Elements(cardHost).OfType<Button>().FirstOrDefault();
                        Require(cardButton != null && cardButton.CornerRadius.TopLeft == ClayVisuals.ContainerRadius,
                            $"La tarjeta Clay en «{shelfName}» se volvió ovalada o perdió el radio {ClayVisuals.ContainerRadius} (actual={cardButton?.CornerRadius.TopLeft}).");
                        if (shelfName is "Álbumes" or "Singles y EPs")
                        {
                            var artBorder = Elements(cardButton!).OfType<Border>()
                                .FirstOrDefault(b => !Equals(b.Tag, ClayVisuals.KeepGeometryTag) && b.Child is Grid);
                            Require(artBorder != null && artBorder.CornerRadius.TopLeft == ClayVisuals.ContainerRadius - 10,
                                $"La portada de lanzamiento Clay debe tener radio concéntrico {ClayVisuals.ContainerRadius - 10} (actual={artBorder?.CornerRadius.TopLeft}).");
                        }
                    }
                }
            }
            if (Elements(catalogTail).OfType<Button>().LastOrDefault(button => button.IsTabStop && button.ActualHeight > 0) is { } last)
            {
                double y = last.TransformToVisual(pagePanel).TransformPoint(new(0, last.ActualHeight)).Y;
                pageScroll.ChangeView(null, Math.Max(0, y - pageScroll.ViewportHeight + 24), null, true);
                await Task.Delay(200);
                last.Focus(FocusState.Keyboard);
                last.StartBringIntoView(new BringIntoViewOptions { AnimationDesired = false });
                await Task.Delay(300);
                double bottom = last.TransformToVisual(pageScroll).TransformPoint(new(0, last.ActualHeight)).Y;
                Require(bottom <= pageScroll.ViewportHeight - ActivePlayerInset + 2, $"El foco de la última tarjeta quedó bajo la cápsula ({bottom:0}/{pageScroll.ViewportHeight - ActivePlayerInset:0}).");
                steps[slug + "-focus-inset"] = true;
                pageScroll.ChangeView(null, 0, null, true);
            }
        }
        async Task CheckArtists()
        {
            int artistsArg = Array.IndexOf(arguments, "--visual-artists");
            if (artistsArg >= 0 && artistsArg + 1 < arguments.Length)
            {
                // Opt-in artist identity review with real search results: featured result, header and the viewport gradient.
                AppWindow.Resize(WindowsIntegration.Scaled(this, 1360, 940));
                var artistStates = new List<object>(); int index = 0;
                foreach (var name in arguments[artistsArg + 1].Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
                {
                    string slug = "artist-" + (++index).ToString("00");
                    model.EmptySearch(); restoringSearch = true; search.Text = model.Query = name; restoringSearch = false;
                    await model.SearchAsync();
                    for (int wait = 0; wait < 60 && !model.SearchSettled; wait++) await Task.Delay(100);
                    await Task.Delay(1500); await Capture(slug + "-search");
                    var found = model.Artists.FirstOrDefault(artist => string.Equals(artist.Name, name, StringComparison.OrdinalIgnoreCase)) ?? model.Artists.FirstOrDefault();
                    Require(found != null, "La búsqueda de " + name + " no devolvió artistas.");
                    await model.ArtistAsync(found!.Id); Require(model.Page == "artist", "No se abrió el artista " + name + ".");
                    for (int wait = 0; wait < 80 && CurrentArtistTheme == null; wait++) await Task.Delay(100);
                    await Task.Delay(2500);
                    if (arguments.Contains("--visual-composed")) await CaptureComposedWindow(slug + "-hero");
                    else await Capture(slug + "-hero");
                    await CheckArtistLayout(slug);
                    pageScroll.ChangeView(null, pageScroll.ScrollableHeight * .5, null, true); await Task.Delay(700); await Capture(slug + "-middle"); CheckArtistBackdrop();
                    pageScroll.ChangeView(null, pageScroll.ScrollableHeight, null, true); await Task.Delay(700); await Capture(slug + "-end"); CheckArtistBackdrop();
                    pageScroll.ChangeView(null, 0, null, true);
                    var theme = CurrentArtistTheme;
                    artistStates.Add(new { name, artist = found.Name, banner = model.CatalogBanner != null, theme, video = ArtistVideoVisible });
                }
                steps["artists"] = artistStates;
            }
        }
        bool parkedPointer = GetCursorPos(out var originalPointer) && SetCursorPos(0, 0);
        try
        {
            if (arguments.Contains("--visual-artists-only")) {
                await CheckArtists();
                await File.WriteAllTextAsync(Path.Combine(directory, "visual-check.json"), JsonSerializer.Serialize(new { passed = true, steps }, Contracts.Json));
                return;
            }
            if (arguments.Contains("--visual-collections-only")) {
                await CheckCollectionsAsync(Capture, steps);
                await File.WriteAllTextAsync(Path.Combine(directory, "visual-check.json"), JsonSerializer.Serialize(new { passed = true, dpi = WindowsIntegration.Dpi(this), steps }, Contracts.Json));
                return;
            }
            if (arguments.Contains("--visual-alerts-only")) {
                AppWindow.Resize(WindowsIntegration.Scaled(this, 1360, 940)); model.ShowLocal("home");
                await model.RunAsync(() => throw new System.Net.Http.HttpRequestException("403 Forbidden", null, System.Net.HttpStatusCode.Forbidden)); await Capture("alert-forbidden");
                Require(model.Error.Length > 0 && !model.Error.Contains("403") && !model.CanRetryError, "La alerta muestra el código o un reintento inútil.");
                await model.RunAsync(() => throw new System.Net.Http.HttpRequestException("502", null, System.Net.HttpStatusCode.BadGateway)); await Capture("alert-retry");
                Require(!model.Error.Contains("502") && model.CanRetryError, "La alerta no ofrece reintentar.");
                model.ShowAlert(AlertSeverity.Success, I18n.T("settings.contact.copied")); await Capture("alert-success");
                await WaitForAsync(() => model.Error.Length == 0, "La confirmación no desapareció.");
                await File.WriteAllTextAsync(Path.Combine(directory, "visual-check.json"), JsonSerializer.Serialize(new { passed = true, steps }, Contracts.Json));
                return;
            }
            if (arguments.Contains("--visual-contact-only")) {
                AppWindow.Resize(WindowsIntegration.Scaled(this, 1360, 940)); model.ShowLocal("settings"); await Task.Delay(300);
                pageScroll.ChangeView(null, pageScroll.ScrollableHeight, null, true); await Task.Delay(300); await Capture("contact-hub");
                model.ShowLocal("settings", "suggest"); await Capture("contact-suggest");
                model.ShowLocal("settings", "report"); await Capture("contact-report");
                pageScroll.ChangeView(null, pageScroll.ScrollableHeight, null, true); await Task.Delay(300); await Capture("contact-report-end");
                var preview = Elements(catalog).OfType<Button>().First(button => AutomationProperties.GetName(button) == I18n.T("settings.contact.preview") || button.Content as string == I18n.T("settings.contact.preview"));
                ((Microsoft.UI.Xaml.Automation.Provider.IInvokeProvider)new Microsoft.UI.Xaml.Automation.Peers.ButtonAutomationPeer(preview)).Invoke();
                TextBox? shown = null;
                await WaitForAsync(() => (shown = VisualTreeHelper.GetOpenPopupsForXamlRoot(root.XamlRoot).SelectMany(popup => Elements(popup.Child)).OfType<TextBox>().FirstOrDefault()) != null, "La vista previa del reporte no se abrió.");
                await File.WriteAllTextAsync(Path.Combine(directory, "contact-report.txt"), shown.Text);
                Require(shown!.Text.StartsWith("[Openfy] Error · Otro · Windows ") && shown.Text.Contains("--- "), "La vista previa no contiene el reporte.");
                await File.WriteAllTextAsync(Path.Combine(directory, "visual-check.json"), JsonSerializer.Serialize(new { passed = true, steps }, Contracts.Json));
                return;
            }
            if (arguments.Contains("--visual-home-only"))
            {
                for (int i = 0; i < 300 && model.RecommendationsBusy; i++) await Task.Delay(100);
                AppWindow.Resize(WindowsIntegration.Scaled(this, 1360, 940)); model.ShowLocal("home"); await Capture("home-desktop");
                Require(HomeLibrarySongs().Count > 0, "La revisión poblada necesita una colección de prueba.");
                Require(!catalog.Children.OfType<TextBlock>().Any(text => text.Text.Contains("Dale play") || text.Text.Contains("Tu música en números")), "El inicio conserva bloques promocionales o métricas.");
                var shelf = catalog.Children.OfType<Microsoft.UI.Xaml.Controls.StackPanel>().FirstOrDefault(panel => Microsoft.UI.Xaml.Automation.AutomationProperties.GetName(panel) == "Sugerencias para ti");
                if (shelf?.Children.OfType<Microsoft.UI.Xaml.Controls.ScrollViewer>().FirstOrDefault() is { } rail && rail.ScrollableWidth > 200)
                {
                    rail.ChangeView(200, null, null, true); await Task.Delay(100);
                    var first = model.Recommendations.Songs[1]; var focusName = "Sugerencias para ti:youtube:" + first.VideoId;
                    FindHomeFocus(catalog, focusName)?.Focus(Microsoft.UI.Xaml.FocusState.Programmatic);
                    renderedHomeKey = ""; await model.RefreshListeningAsync(); await Task.Delay(150);
                    var restoredShelf = catalog.Children.OfType<Microsoft.UI.Xaml.Controls.StackPanel>().First(panel => Microsoft.UI.Xaml.Automation.AutomationProperties.GetName(panel) == "Sugerencias para ti");
                    var restoredRail = restoredShelf.Children.OfType<Microsoft.UI.Xaml.Controls.ScrollViewer>().First();
                    Require(Math.Abs(restoredRail.HorizontalOffset - 200) < 2, "La actualización perdió el desplazamiento horizontal.");
                    Require(Microsoft.UI.Xaml.Input.FocusManager.GetFocusedElement(root.XamlRoot) is Microsoft.UI.Xaml.Controls.Button focused && Microsoft.UI.Xaml.Automation.AutomationProperties.GetAutomationId(focused) == focusName, "La actualización perdió el foco.");
                    steps["home-refresh-preserved"] = true; restoredRail.ChangeView(0, null, null, true);
                }
                AppWindow.Resize(WindowsIntegration.Scaled(this, 960, 760)); await Capture("home-compact");
                AppWindow.Resize(WindowsIntegration.Scaled(this, 780, 720)); await Capture("home-narrow");
                await model.ShowMostPlayedAsync(); await Capture("home-listening");
                await File.WriteAllTextAsync(Path.Combine(directory, "visual-check.json"), JsonSerializer.Serialize(new { passed = true, steps }, Contracts.Json));
                return;
            }
            if (!arguments.Contains("--visual-catalog-only"))
            {
            AppWindow.Resize(WindowsIntegration.Scaled(this, 1360, 940)); model.ShowLocal("home"); await Capture("01-home-empty");
            VerifyClayAppearance(tinted: false, checkSidePanel: false, checkSettings: false);
            if (Ui.IsClay)
            {
                var pebble = Elements(playerPill).OfType<Button>().Single(button => button.Tag as string is "play" or "pause");
                VerifyDisabledClayPebble(pebble, tinted: false);
                steps["capsule-disabled-pebble"] = new { pebble.ActualWidth, pebble.ActualHeight,
                    cornerRadius = pebble.CornerRadius.TopLeft };
                await CheckShadowRecycling();
            }
            if (Ui.IsMinimal) VerifyOpaqueAppearance();
            else Require(playerPill.ActualWidth == EmptyPlayerWidth && playerPill.ActualHeight == EmptyPlayerHeight && playerPill.CornerRadius.TopLeft == (Ui.IsClay ? ClayVisuals.ContainerRadius : 32),
                "El reproductor sin canción no es una cápsula compacta.");
            bool systemTransparency = transparencySettings.AdvancedEffectsEnabled;
            string originalTransparency = model.Settings.Transparency;
            SetTransparency("default", systemTransparency);
            steps["transparency-default"] = new { advancedEffectsEnabled = systemTransparency, glass = systemTransparency };
            Require(pagePanel?.Padding.Bottom == (Ui.IsMinimal ? 32 : ActivePlayerInset) && pageScroll.Margin.Bottom == 0,
                "Falta el espacio inferior de la página.");
            int fixture = Array.IndexOf(arguments, "--visual-fixtures");
            if (fixture >= 0 && fixture + 1 < arguments.Length)
            {
                string[] files = Directory.GetFiles(Path.GetFullPath(arguments[fixture + 1]), "*.mp3");
                await model.Host.CallAsync<JsonElement>("importPaths", new { paths = files });
                for (int i = 0; i < 120; i++) { await model.RefreshAsync(); if (model.Library.Tracks.Count >= files.Length) break; await Task.Delay(100); }
                Require(model.Library.Tracks.Count >= files.Length && files.Length > 0, "No se importaron las muestras de diseño.");
            }
            model.ShowLocal("home"); await Capture("02-home");
            model.ShowLocal("library");
            root.UpdateLayout();
            pageScroll.ChangeView(0, 0, null, true);
            await Task.Delay(200);
            root.UpdateLayout();
            if (model.Songs.Any(song => !string.IsNullOrEmpty(song.Artwork)))
            {
                for (int attempt = 0; attempt < 50; attempt++)
                {
                    var covers = Elements(tracks).OfType<TrackArtwork>()
                        .Where(art => art.IsLoaded && !string.IsNullOrEmpty(art.ArtworkUrl)).ToArray();
                    if (covers.Length > 0 && covers.All(art =>
                        Ui.Find<Image>(art)?.Source is BitmapImage { PixelWidth: > 0 })) break;
                    await Task.Delay(100);
                }
            }
            await Capture("03-library-songs");
            if (Ui.IsClay)
            {
                var chip = Elements(catalog).OfType<ClayVisuals.ClayChoice>().Single(choice => choice.Selected);
                await CheckClayKeyboardFocus(chip, "03-clay-chip-focus");
            }
            libraryTab = "albums"; BuildCatalog(); await Capture("04-library-albums");
            libraryTab = "artists"; BuildCatalog(); await Capture("05-library-artists");
            if (Ui.IsClay && model.Library.Tracks.FirstOrDefault() is { } artistTrack)
            {
                await model.NavigateLocalArtistAsync(artistTrack.Artist);
                for (int wait = 0; wait < 20 && model.CatalogArtwork != null && CurrentArtistTheme == null; wait++) await Task.Delay(100);
                await Capture("05-clay-artist");
                Require(createPlaylistButton?.Foreground is SolidColorBrush createInk &&
                    createInk.Color == ArtistThemes.Color(ClayVisuals.EffectivePalette(true).Text),
                    "Crear playlist perdió el estilo de Clay oscuro sobre la ficha teñida.");
                model.ShowLocal("library");
            }
            model.FilterLibrary("NO-MATCH-OPENFY"); Require(model.Songs.Count == 0, "El filtro no se aplicó."); await Capture("06-filter-empty"); model.FilterLibrary("");
            if (model.Library.Tracks.FirstOrDefault() is { } first)
            {
                await model.NavigateLocalAlbumAsync(first.AlbumId);
                Require(model.Songs.All(song => song.Album == first.Album), "El álbum mezcló canciones.");
                for (int wait = 0; wait < 20 && model.CatalogArtwork != null && albumDominant == null; wait++) await Task.Delay(100);
                await Capture("07-album");
                VerifyClayAppearance(tinted: true, checkSidePanel: false, checkSettings: false);
                VerifyMinimalAppearance(checkSettings: false);
                Require(albumCover?.ActualWidth == 224 && root.Background == frameBackground &&
                    frameBackground.Color == ArtistThemes.Color(albumTintTarget.Background) &&
                    frameMuted.Color == ArtistThemes.Color(albumTintTarget.Muted), "Falta la portada o el tinte del álbum.");
                if (tracks.ContainerFromIndex(0) is ListViewItem albumRow && albumRow.ContentTemplateRoot is Grid albumRowGrid)
                {
                    var number = albumRowGrid.FindName("TrackNumber") as TextBlock;
                    var hoverPlay = albumRowGrid.FindName("TrackNumberHoverPlay") as Border;
                    Require(number?.Visibility == Visibility.Visible && hoverPlay?.Visibility == Visibility.Collapsed,
                        "La fila del álbum debe mostrar el número antes de enfocarla.");
                    Require(albumRow.Focus(FocusState.Keyboard), "No se pudo enfocar la primera canción del álbum.");
                    await Capture("07-album-focus");
                    Require(number?.Visibility == Visibility.Collapsed && hoverPlay?.Visibility == Visibility.Visible,
                        "La fila del álbum no reemplazó el número por el icono de reproducción al enfocarse.");
                    search.Focus(FocusState.Programmatic);
                    await Task.Delay(50);
                    Require(number?.Visibility == Visibility.Visible && hoverPlay?.Visibility == Visibility.Collapsed,
                        "La fila del álbum no restauró el número al perder el foco.");
                }
                AppWindow.Resize(WindowsIntegration.Scaled(this, 900, 760));
                await Capture("07-album-medium");
                Require(albumCover?.ActualWidth == 168, "La portada de álbum mediana no mide 168.");
                AppWindow.Resize(WindowsIntegration.Scaled(this, 740, 760));
                await Capture("07-album-compact");
                Require(CompactAlbum, "El álbum estrecho no usa la composición compacta.");
                AppWindow.Resize(WindowsIntegration.Scaled(this, 1360, 940));
                var song = model.Describe(new("local", first.Id)); await model.FavoriteAsync(song); model.ShowLocal("favorites"); Require(model.Songs.Any(row => row.Key == song.Key), "No se guardó el favorito."); await Capture("08-favorites");
                await model.CreatePlaylistAsync("Para el camino"); var playlist = model.Library.Playlists.First(list => list.Name == "Para el camino"); await model.AddToPlaylistAsync(song, playlist); model.ShowLocal("playlist", playlist.Id); Require(model.Songs.Count == 1, "La playlist no contiene su canción."); await Capture("09-playlist");
                model.Volume = 0; await model.PlayAsync(song, model.Library.Tracks.Select(track => model.Describe(new("local", track.Id)))); await Task.Delay(300); model.Engine.Pause(); model.Tick();
                model.Shuffle(); Require(model.ShuffleEnabled, "El modo aleatorio no se activó."); model.CycleRepeat(); Require(model.RepeatMode == "all", "El modo repetir no se activó.");
                Require(model.Duration > 0, "La canción de prueba no tiene duración.");
                await model.SeekAsync(Math.Min(25, model.Duration * .35));
                await Capture("09-player");
                if (Ui.IsClay)
                {
                    var pebble = Elements(playerPill).OfType<Button>().Single(button => button.Tag as string is "play" or "pause");
                    Require(ClayVisuals.HasDropShadow(pebble), "Falta la sombra del guijarro.");
                    await CheckClayKeyboardFocus(pebble, "09-clay-pebble-focus");
                }
                var seek = Elements(playerPill).OfType<Slider>().Single(slider => slider.Name == "PillSeek");
                if (Ui.IsMinimal)
                {
                    var rail = Elements(seek).OfType<Microsoft.UI.Xaml.Shapes.Rectangle>().Single(line => line.Name == "HorizontalTrackRect");
                    var progress = Elements(seek).OfType<Microsoft.UI.Xaml.Shapes.Rectangle>().Single(line => line.Name == "HorizontalDecreaseRect");
                    Require(rail.Height == 2 && rail.VerticalAlignment == VerticalAlignment.Top &&
                        Math.Abs(progress.ActualWidth / rail.ActualWidth - seek.Value / seek.Maximum) < .02,
                        "El raíl anclado no coincide con el progreso.");
                    Require(seek.Focus(FocusState.Keyboard), "No se pudo enfocar el raíl anclado.");
                    await CaptureComposedWindow("09-player-scrub");
                    search.Focus(FocusState.Programmatic);
                }
                else
                {
                var elapsed = Elements(playerPill).OfType<TextBlock>().Single(text => text.Name == "PillElapsed");
                var remaining = Elements(playerPill).OfType<TextBlock>().Single(text => text.Name == "PillRemaining");
                var timing = (FrameworkElement)elapsed.Parent;
                var track = Elements(seek).OfType<Rectangle>().Single(line => line.Name == "HorizontalTrackRect");
                var fill = Elements(seek).OfType<Rectangle>().Single(line => line.Name == "HorizontalDecreaseRect");
                double Height(Rectangle line) => line.Height * (line.RenderTransform is ScaleTransform scale ? scale.ScaleY : 1);
                double trackRestHeight = Ui.IsClay ? 6 : 3;
                Require(seek.ActualHeight == 22 && timing.Opacity == 0 && Height(track) == trackRestHeight && Height(fill) == 3 &&
                    Math.Abs(fill.ActualWidth / track.ActualWidth - seek.Value / seek.Maximum) < .02,
                    "La pista en reposo no coincide con la posición o el tamaño esperado.");
                if (Ui.IsClay) await CheckTrackRim(seek, track, "timeline");
                Require(seek.Focus(FocusState.Keyboard), "No se pudo enfocar la posición de reproducción.");
                // The blurred song details are a composition visual, which RenderTargetBitmap omits.
                await CaptureComposedWindow("09-player-scrub");
                Require(timing.Opacity == 1 && remaining.Text.StartsWith('−') && Height(track) == 6 && Height(fill) == 6,
                    "Al enfocar la pista no se mostraron los tiempos o el grosor esperado.");
                search.Focus(FocusState.Programmatic);
                await Task.Delay(200);
                Require(timing.Opacity == 0 && Height(track) == trackRestHeight && Height(fill) == 3, "La pista no volvió al reposo al perder el foco.");
                if (Ui.IsClay)
                {
                    var volumeButton = Elements(playerPill).OfType<Button>().Single(button => AutomationProperties.GetName(button) == "Volumen");
                    var flyout = (Flyout)volumeButton.Flyout;
                    flyout.ShowAt(volumeButton);
                    try
                    {
                        await Task.Delay(300);
                        var slider = (Slider)flyout.Content;
                        var volumeTrack = Elements(slider).OfType<Rectangle>().Single(line => line.Name == "HorizontalTrackRect");
                        await CheckTrackRim(slider, volumeTrack, "volume");
                        await CaptureElement("09-clay-volume", slider);
                    }
                    finally { flyout.Hide(); }
                    search.Focus(FocusState.Programmatic);
                }
                }
                var beforeQueueWidth = pageScroll.ActualWidth;
                while (model.ShuffleEnabled) model.Shuffle();
                queueVisible = true; BuildSide(); await Capture("10-queue");
                if (Ui.IsMinimal)
                    Require(Math.Abs(beforeQueueWidth - pageScroll.ActualWidth - sidePanel.ActualWidth) < 2,
                        "El panel de cola no redujo el ancho del contenido.");
                else Require(playerPill.ActualWidth == PlayerMaxWidth && playerPill.ActualHeight == ActivePlayerHeight &&
                    playerPill.CornerRadius.TopLeft == (Ui.IsClay ? ClayVisuals.ContainerRadius : 36) && playerPill.Margin.Bottom == PlayerMargin && sidePanel.Margin.Bottom == ActivePlayerInset &&
                    Grid.GetColumn(playerPill) == 1, "El reproductor o la cola invaden el espacio de la otra columna.");
                if (Ui.Find<ListView>(side) is { Items.Count: > 1 } queueRows)
                {
                    queueRows.SelectedIndex = 1;
                    if (queueRows.ContainerFromIndex(1) is ListViewItem queued && queued.ContentTemplateRoot is Grid rowTemplate && rowTemplate.Children[0] is TextBlock grip)
                    {
                        Require(queued.Focus(FocusState.Keyboard), "No se pudo enfocar una fila de la cola.");
                        await Capture("10-queue-selected");
                        Require(grip.Opacity == 1, "El agarre de la cola no se resaltó con el foco.");
                        if (Ui.IsClay)
                        {
                            var bar = rowTemplate.FindName("QueueSelectionBar") as Border;
                            Require(bar is { Width: 3, Visibility: Visibility.Visible, Background: SolidColorBrush accent }
                                && accent.Color == queueAccent.Color, "Falta la barra de acento en la fila de cola seleccionada.");
                            queueRows.SelectedIndex = -1;
                            Require(bar!.Visibility == Visibility.Collapsed, "La barra de la cola sigue visible al quitar la selección.");
                            queueRows.SelectedIndex = 1;
                        }
                        search.Focus(FocusState.Programmatic);
                    }
                }
                if (song.Artwork != null && tracks.ContainerFromIndex(0) is Microsoft.UI.Xaml.Controls.ListViewItem row && row.ContentTemplateRoot != null) {
                    var art = Ui.Find<TrackArtwork>(row.ContentTemplateRoot);
                    Require(art != null && Ui.Find<Microsoft.UI.Xaml.Controls.Image>(art)?.Source != null, "Falta la portada de la fila después de iniciar la canción.");
                }
                var glassAlbum = model.Library.Tracks.FirstOrDefault(track => track.AlbumId != first.AlbumId && track.Artwork != null) ?? first;
                await model.NavigateLocalAlbumAsync(glassAlbum.AlbumId);
                for (int wait = 0; wait < 30 && glassAlbum.Artwork != null && albumTintInput == null; wait++) await Task.Delay(100);
                await Capture("10-queue-tinted");
                VerifyClayAppearance(tinted: true, checkSidePanel: true, checkSettings: false);
                VerifyMinimalAppearance(checkSettings: false);
                if (!Ui.IsMinimal) Require(sidePanel.CornerRadius.TopLeft == (Ui.IsClay ? ClayVisuals.ContainerRadius : 20) && playbackFallback.Color == playerGlass.TintColor &&
                    sidePanelGlass.TintColor == playerGlass.TintColor && sidePanelGlass.FallbackColor == sidePanelGlass.TintColor &&
                    (glassAlbum.Artwork == null || albumTintInput != null), "El cristal de la cola perdió el tinte del álbum.");

                // Put the cover behind each glass surface so the blur is visible in the paired captures.
                queueVisible = false; BuildSide();
                AppWindow.Resize(WindowsIntegration.Scaled(this, 1360, 460));
                SetTransparency("off", false);
                await CaptureComposedWindow("09-player-solid");
                SetTransparency("on", true);
                await CaptureComposedWindow("09-player-glass");
                AppWindow.Resize(WindowsIntegration.Scaled(this, 740, 760));
                queueVisible = true; BuildSide();
                await CaptureComposedWindow("10-queue-glass");
                SetTransparency("off", false);
                await CaptureComposedWindow("10-queue-solid");
                string opaqueBrush = Ui.IsClay ? nameof(LinearGradientBrush) : nameof(SolidColorBrush);
                steps["transparency-forced"] = new { on = Ui.IsLiquid ? nameof(GlassBrush) : opaqueBrush, off = opaqueBrush };

                AppWindow.Resize(WindowsIntegration.Scaled(this, 1360, 940));
                SetTransparency("on", true);
                queueVisible = false; lyricsVisible = true; model.LyricsVisible = true; await model.LoadLyricsAsync(); BuildSide();
                CheckPlaybackBrushes(true);
                await Capture("11-lyrics");
                if (Ui.IsClay)
                {
                    lyricsVisible = model.LyricsVisible = false; BuildSide();
                    await Task.Delay(320);
                    model.ShowLocal("settings");
                    await Task.Delay(120);
                    lyricsVisible = true; model.LyricsVisible = true; BuildSide();
                    await CaptureComposedWindow("11-clay-lyrics-mid", settleDelayMs: 65);
                    await Task.Delay(320);
                }
                lyricsVisible = model.LyricsVisible = false; BuildSide();
            }
            model.Settings.Transparency = originalTransparency;
            UpdatePlaybackTransparency();
            model.EmptySearch(); await Capture("12-search"); model.ShowLocal("settings"); await Capture("13-settings");
            await model.NavigateLocalAsync("settings", "personalization");
            Require(model.Page == "settings" && model.SettingsSection == "personalization", "No se abrió la subpágina de Personalización.");
            Require(Run("back"), "El historial no regresó desde la subpágina de Personalización al Hub.");
            await WaitForAsync(() => model.Page == "settings" && model.SettingsSection == "" && !model.Busy, "El historial no volvió al Hub de Ajustes.");
            model.ShowLocal("settings", "equalizer");
            await Task.Delay(450); root.UpdateLayout();
            Require(equalizerSection != null, "La subpágina del ecualizador no se cargó en Ajustes.");
            await Capture("13-settings-equalizer-off");
            model.SelectEqualizerPreset("rock"); model.SetEqualizerBand(4, 4.5); await Task.Delay(500);
            Require(model.EqualizerEnabled, "Elegir un preajuste no activó el ecualizador.");
            await Capture("13-settings-equalizer-on");
            model.ResetEqualizer(); model.SetEqualizerEnabled(false); await Task.Delay(300);
            model.ShowLocal("settings", "transitions");
            await Task.Delay(350); root.UpdateLayout();
            Require(transitionsSection != null, "La subpágina de transiciones no se cargó en Ajustes.");
            personalizationTab = "theme";
            model.ShowLocal("settings", "personalization");
            // The rebuilt Clay cards attach their composition shadows after layout.
            if (Ui.IsClay) await Task.Delay(450);
            root.UpdateLayout();
            VerifyClayAppearance(tinted: false, checkSidePanel: false, checkSettings: true);
            VerifyMinimalAppearance(checkSettings: true);
            if (!Ui.IsClay && !Ui.IsMinimal)
            {
                var selectedCard = Elements(catalog).OfType<Button>().Single(card => Equals(card.Tag, ThemeStartup.Theme));
                var checkBadge = Elements(selectedCard).OfType<Border>().Single(border => border.Name == "ThemeCheck");
                Require(checkBadge.Visibility == Visibility.Visible && checkBadge.Background is SolidColorBrush checkBg &&
                    checkBg.Color == Ui.Brush(Ui.P.Accent).Color,
                    "El distintivo de tema seleccionado perdió el color de acento tras Appearance.Apply.");
            }
            if (Ui.IsClay)
            {
                var themeCard = Elements(catalog).OfType<ClayVisuals.ClayChoice>()
                    .Single(card => Equals(card.Tag, "clay"));
                await CheckClayKeyboardFocus(themeCard, "13-clay-theme-card-focus");
                var heading = Elements(catalog).OfType<TextBlock>().First(block => block.Text == I18n.T("settings.personalization.title"));
                heading.StartBringIntoView(new BringIntoViewOptions { AnimationDesired = false, VerticalAlignmentRatio = .04 });
                await Capture("13-clay-personalization");
                if (ThemeStartup.FontChoice == BrandingCatalog.DefaultFont && ThemeStartup.CustomFont == null)
                    steps["rubik"] = await VerifyBundledRubikAsync(heading);
            }
            personalizationTab = "logo";
            model.ShowLocal("settings", "personalization");
            if (Ui.IsClay)
            {
                await Task.Delay(450); root.UpdateLayout();
                var logoCard = Elements(catalog).OfType<ClayVisuals.ClayChoice>().Single(card => card.Selected &&
                    AutomationProperties.GetAutomationId(card) == "clay-logo-" + model.Settings.Logo);
                Require(logoCard.Background is LinearGradientBrush logoWell &&
                    logoWell.GradientStops[1].Color == ArtistThemes.Color(ClayVisuals.Tokens.Well) &&
                    Elements(logoCard).OfType<Border>().Any(border => Equals(border.Tag, ClayVisuals.KeepGeometryTag) &&
                        border.Width == 22 && border.Background == null && border.Visibility == Visibility.Visible),
                    "El logotipo seleccionado debe mostrar el hueco y una marca sin relleno.");
                await CheckClayKeyboardFocus(logoCard, "13-clay-logo-card-focus");
            }
            var logoHeading = Elements(catalog).OfType<TextBlock>()
                .FirstOrDefault(item => item.Text == I18n.T("settings.personalization.logo.title"));
            if (logoHeading != null)
            {
                logoHeading.StartBringIntoView(new BringIntoViewOptions { AnimationDesired = false, VerticalAlignmentRatio = 0.04 });
                await Capture("13-settings-branding");
                string savedLogo = model.Settings.Logo;
                model.Settings.Logo = "lilac";
                ((App)Application.Current).ApplyLogo();
                model.ShowLocal("settings", "personalization");
                Elements(catalog).OfType<TextBlock>()
                    .FirstOrDefault(item => item.Text == I18n.T("settings.personalization.logo.title"))
                    ?.StartBringIntoView(new BringIntoViewOptions { AnimationDesired = false, VerticalAlignmentRatio = 0.04 });
                await Capture("13-settings-branding-lilac");
                model.Settings.Logo = savedLogo;
                ((App)Application.Current).ApplyLogo();
            }
            personalizationTab = "theme";
            model.ShowLocal("settings", "playback");
            if (Ui.IsClay) { await Task.Delay(450); root.UpdateLayout(); }
            VerifyClayAppearance(tinted: false, checkSidePanel: false, checkSettings: false, checkPlayback: true);
            var transparencyGroup = Elements(catalog).OfType<FrameworkElement>()
                .Single(el => AutomationProperties.GetAutomationId(el) == "transparency-choice");
            var initialTransparencyChip = Elements(catalog).OfType<Button>()
                .Single(button => AutomationProperties.GetAutomationId(button) == "transparency-choice-" + originalTransparency);
            Require(AutomationProperties.GetItemStatus(initialTransparencyChip) == I18n.T("settings.personalization.selectedState"),
                "El selector no muestra la opción de transparencia guardada.");
            await SelectTransparency("on", true);
            await SelectTransparency("off", false);
            await SelectTransparency("default", systemTransparency);
            await SelectTransparency(originalTransparency,
                originalTransparency == "on" || (originalTransparency == "default" && systemTransparency));
            transparencyGroup.StartBringIntoView(new BringIntoViewOptions { AnimationDesired = false });
            await Capture("13-settings-transparency");
            steps["transparency-settings"] = true;
            AppWindow.Resize(WindowsIntegration.Scaled(this, 960, 760)); model.ShowLocal("home"); await Capture("14-home-compact"); model.ShowLocal("library"); await Capture("15-library-compact"); model.ShowLocal("settings"); await Capture("16-settings-compact");
            AppWindow.Resize(WindowsIntegration.Scaled(this, 780, 720)); model.ShowLocal("library"); await Capture("17-library-narrow");
            if (model.Current != null)
            {
                AppWindow.Resize(WindowsIntegration.Scaled(this, 650, 720)); await Capture("17-player-overflow");
                var more = Elements(playerPill).OfType<Button>().Single(button => AutomationProperties.GetName(button) == "Más opciones de reproducción");
                Require(more.ActualWidth == 40 && more.Visibility == Visibility.Visible && more.Flyout is MenuFlyout overflow &&
                    overflow.Items.OfType<MenuFlyoutItem>().Any(item => item.Text == "Cola de reproducción" && item.Visibility == Visibility.Visible),
                    "El menú del reproductor no conserva el acceso a la cola en una ventana estrecha.");
            }
            AppWindow.Resize(WindowsIntegration.Scaled(this, 1360, 940)); await model.ShowMostPlayedAsync(); await Capture("21-most-played");
            }
            if (arguments.Contains("--visual-online"))
            {
                AppWindow.Resize(WindowsIntegration.Scaled(this, 1360, 940)); model.EmptySearch(); restoringSearch = true; search.Text = model.Query = "Daft Punk"; restoringSearch = false;
                await model.SearchAsync(); Require(model.Songs.Count > 0 && model.Artists.Count > 0, $"La búsqueda real no produjo canciones y artistas (canciones={model.Songs.Count}, artistas={model.Artists.Count}, página={model.Page}). " + model.Error); await Capture("18-search-results");
                SelectSearchCategory("song"); await Task.Delay(150); ActiveSearchScroll()?.ChangeView(null, 200, null, true); await Task.Delay(150);
                double expectedTrack = ActiveSearchScroll()?.VerticalOffset ?? 0;
                var found = model.Artists[0]; int songs = model.Songs.Count; await model.ArtistAsync(found.Id); Require(model.Page == "artist", "No se abrió el artista."); await Capture("19-artist");
                if (model.Albums.FirstOrDefault() is { } album) { await model.AlbumAsync(album.Id); Require(model.Page == "album" && model.Songs.Count > 0, "No se abrió el álbum."); await Capture("20-catalog-album"); }
                ReturnToSearch(); await Task.Delay(450); Require(model.Page == "search" && model.Query == "Daft Punk" && model.Songs.Count == songs, "No se restauró la búsqueda tras visitar el catálogo.");
                double actualTrack = ActiveSearchScroll()?.VerticalOffset ?? 0;
                Require(searchCategory == "song" && Math.Abs(actualTrack - expectedTrack) < 2, $"No se restauró el desplazamiento de canciones ({actualTrack}/{expectedTrack})."); steps["search-restoration"] = new { actualTrack, expectedTrack, category = searchCategory };

            }
            await CheckArtists();
            Require(string.IsNullOrEmpty(model.Error), model.Error);
            await File.WriteAllTextAsync(Path.Combine(directory, "visual-check.json"), JsonSerializer.Serialize(new { passed = true, steps }, Contracts.Json));
        }
        catch (Exception error) { await File.WriteAllTextAsync(Path.Combine(directory, "visual-check.json"), JsonSerializer.Serialize(new { passed = false, error = error.ToString(), steps }, Contracts.Json)); }
        finally
        {
            if (parkedPointer && GetCursorPos(out var current) && current.X == 0 && current.Y == 0)
                SetCursorPos(originalPointer.X, originalPointer.Y);
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ScreenPoint { public int X, Y; }

    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out ScreenPoint point);

    [DllImport("user32.dll")]
    private static extern bool SetCursorPos(int x, int y);

    internal static void VerifyDisabledClayPebble(Button button, bool tinted, bool fixedDark = false)
    {
        const string Background = "ButtonBackgroundDisabled", Foreground = "ButtonForegroundDisabled", Border = "ButtonBorderBrushDisabled";
        var host = ArtistThemes.Color(ClayVisuals.ChromeFill(tinted, fixedDark));
        var accent = ArtistThemes.Color(ClayVisuals.EffectiveTokens(tinted, fixedDark).Pebble.Fill);
        byte Mix(byte under, byte over) => (byte)Math.Round(under + (over - under) * .45);
        var expected = Color.FromArgb(255, Mix(host.R, accent.R), Mix(host.G, accent.G), Mix(host.B, accent.B));
        var ink = ArtistThemes.Color(ClayVisuals.EffectivePalette(tinted, fixedDark).OnAccent);
        var presenter = Ui.Find<ContentPresenter>(button);
        if (button.IsEnabled || ClayVisuals.HasDropShadow(button) ||
            button.Resources[Background] is not SolidColorBrush fill || fill.Color != expected ||
            button.Resources[Foreground] is not SolidColorBrush text || text.Color != ink ||
            button.Resources[Border] is not SolidColorBrush border || border.Color.A != 0 ||
            presenter?.Background is not SolidColorBrush displayed || displayed.Color != expected)
            throw new InvalidOperationException($"El guijarro deshabilitado debe mostrar acento al 45 %, tinta OnAccent y ningún relieve. " +
                $"Fondo visible: {(presenter?.Background as SolidColorBrush)?.Color}, esperado: {expected}, " +
                $"recurso: {(button.Resources[Background] as SolidColorBrush)?.Color}, habilitado: {button.IsEnabled}.");
    }

    private async Task<object> VerifyBundledRubikAsync(TextBlock heading)
    {
        var original = heading.FontFamily;
        if (!original.Source.EndsWith("/Rubik-wght.ttf#Rubik", StringComparison.Ordinal))
            throw new InvalidOperationException("El título no solicita la familia Rubik incluida en Openfy.");

        // A fixed on-screen probe avoids clipping the title when its settings section is scrolled.
        var probe = new TextBlock
        {
            Text = heading.Text, FontSize = heading.FontSize, FontWeight = heading.FontWeight,
            FontFamily = original, Foreground = Ui.Brush(Ui.P.Text), TextWrapping = TextWrapping.NoWrap
        };
        var host = new Grid { Width = 360, Height = 48, HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center, IsHitTestVisible = false, Children = { probe } };
        Canvas.SetZIndex(host, 100);
        async Task<byte[]> RenderGlyphs()
        {
            root.UpdateLayout();
            await Task.Delay(100);
            var bitmap = new RenderTargetBitmap();
            await bitmap.RenderAsync(host);
            return (await bitmap.GetPixelsAsync()).ToArray();
        }

        root.Children.Add(host);
        try
        {
            var rendered = await RenderGlyphs();
            // Keep the same text element and force the font loader down its missing-file path.
            probe.FontFamily = new("ms-appx:///Assets/Fonts/MissingRubik.ttf#Rubik");
            var fallback = await RenderGlyphs();
            int inkPixels = Enumerable.Range(0, rendered.Length / 4).Count(i => rendered[4 * i + 3] != 0);
            int fallbackInkPixels = Enumerable.Range(0, fallback.Length / 4).Count(i => fallback[4 * i + 3] != 0);
            if (inkPixels < 20 || fallbackInkPixels < 20 || rendered.AsSpan().SequenceEqual(fallback))
                throw new InvalidOperationException("El renderizado del título no distingue Rubik de la fuente de respaldo.");
            return new { source = original.Source, inkPixels, fallbackInkPixels, differsFromFallback = true };
        }
        finally { root.Children.Remove(host); }
    }

    [ComImport, Guid("3628E81B-3CAC-4C60-B7F4-23CE0E0C3356"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IGraphicsCaptureItemInterop
    {
        nint CreateForWindow(nint window, in Guid iid);
    }

    internal static GraphicsCaptureItem CaptureItemForWindow(nint window)
    {
        var interop = GraphicsCaptureItem.As<IGraphicsCaptureItemInterop>();
        var item = interop.CreateForWindow(window, new Guid("79C3F95B-31F7-4EC2-A464-632EF5D30760"));
        try { return GraphicsCaptureItem.FromAbi(item); }
        finally { Marshal.Release(item); }
    }

    internal async Task VerifyLightModeAppearanceAsync()
    {
        if (!ThemeStartup.Light) return;
        static void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
        static IEnumerable<DependencyObject> Walk(DependencyObject node)
        {
            yield return node;
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(node); i++)
                foreach (var child in Walk(VisualTreeHelper.GetChild(node, i))) yield return child;
        }
        string originalPage = model.Page;
        string originalSettingsSection = model.SettingsSection;
        string? originalPlaylist = model.CurrentPlaylist?.Id;
        string originalTransparency = model.Settings.Transparency;
        bool originalQueue = queueVisible, originalLyrics = lyricsVisible;
        Openfy.Windows.ViewModels.SongRow? addedFavorite = null;
        try
        {
            if (!model.Library.Tracks.Any(t => t.Favorite) && !model.Library.SavedSongs.Any(s => s.Favorite) && model.Library.Tracks.FirstOrDefault() is { } first)
            {
                addedFavorite = model.Describe(new("local", first.Id));
                await model.FavoriteAsync(addedFavorite);
            }
            model.ShowLocal("favorites");
            root.UpdateLayout();
            var expectedText = Ui.Brush(Ui.P.Text).Color;
            var buttons = Walk(catalog).OfType<Button>().ToArray();
            foreach (var name in new[] { "Reproducir esta colección en aleatorio", "Descargar favoritas" })
            {
                var button = buttons.FirstOrDefault(item => AutomationProperties.GetName(item) == name);
                Require(button != null, $"Falta el botón {name} en Favoritas.");
                Require(button!.Foreground is SolidColorBrush fg && fg.Color == expectedText, $"El botón {name} no usa el color de texto del tema claro.");
                foreach (var text in Walk(button).OfType<TextBlock>())
                    Require(text.Foreground is SolidColorBrush tfg && tfg.Color == expectedText, $"La etiqueta de {name} perdió contraste en modo claro.");
                foreach (var shape in Walk(button).OfType<Microsoft.UI.Xaml.Shapes.Shape>())
                    Require(shape.Stroke is SolidColorBrush sfg && sfg.Color == expectedText, $"El icono de {name} perdió contraste en modo claro.");
            }
            var downloaded = Walk(catalog).OfType<Microsoft.UI.Xaml.Controls.Primitives.ToggleButton>()
                .FirstOrDefault(toggle => AutomationProperties.GetName(toggle) == "Solo descargadas");
            Require(downloaded != null, "Falta el filtro Solo descargadas en Favoritas.");
            Require(downloaded!.Resources.TryGetValue("ToggleButtonBackgroundChecked", out var checkedBg)
                && (Ui.IsClay ? checkedBg is LinearGradientBrush : checkedBg is SolidColorBrush checkedBrush && checkedBrush.Color != Ui.Brush(Ui.P.Accent).Color),
                "Solo descargadas usa un fondo sólido de acento que tapa su texto.");

            model.Settings.Transparency = "on";
            queueVisible = true; lyricsVisible = false;
            BuildSide(); UpdatePlaybackTransparency();
            root.UpdateLayout();
            if (Ui.IsLiquid)
            {
                Require(sidePanel.Background is GlassBrush, "La cola en modo claro no usa GlassBrush cuando la transparencia está activada.");
                model.Settings.Transparency = "off";
                UpdatePlaybackTransparency();
                root.UpdateLayout();
                Require(sidePanel.Background is SolidColorBrush, "La cola no volvió a SolidColorBrush al desactivar la transparencia.");
            }
            else
            {
                Require(Ui.IsClay ? IsOpaqueClayBrush(sidePanel.Background) : sidePanel.Background is SolidColorBrush, "La cola en tema opaco debe usar SolidColorBrush incluso con la transparencia activada.");
                Require(Ui.IsClay ? IsOpaqueClayBrush(playerPill.Background) : playerPill.Background is SolidColorBrush, "La cápsula del reproductor en tema opaco debe usar SolidColorBrush.");
                Require(Ui.IsClay ? IsOpaqueClayBrush(sidebarShell?.Background) : sidebarShell?.Background is SolidColorBrush, "La barra lateral en tema opaco debe usar SolidColorBrush.");
                VerifyClayAppearance(tinted: AlbumSurfacePage || ArtistSurfacePage, checkSidePanel: true, checkSettings: false);
                VerifyMinimalAppearance(checkSettings: false);
                model.Settings.Transparency = "off";
                UpdatePlaybackTransparency();
                root.UpdateLayout();
                Require(Ui.IsClay ? IsOpaqueClayBrush(sidePanel.Background) : sidePanel.Background is SolidColorBrush, "La cola no mantuvo SolidColorBrush al desactivar la transparencia.");
            }
        }
        finally
        {
            if (addedFavorite != null) await model.FavoriteAsync(addedFavorite);
            queueVisible = originalQueue; lyricsVisible = originalLyrics;
            model.Settings.Transparency = originalTransparency;
            BuildSide(); UpdatePlaybackTransparency();
            if (originalPage is "home" or "library" or "favorites" or "downloads" or "settings" or "playlist")
                model.ShowLocal(originalPage, originalPage == "settings" ? originalSettingsSection : originalPlaylist);
        }
    }

    internal void VerifyOpaqueAppearance()
    {
        static void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
        string originalTransparency = model.Settings.Transparency;
        bool originalQueue = queueVisible, originalLyrics = lyricsVisible;
        try
        {
            model.Settings.Transparency = "on";
            queueVisible = true; lyricsVisible = false;
            BuildSide(); UpdatePlaybackTransparency();
            root.UpdateLayout();
            Require(Ui.IsClay ? IsOpaqueClayBrush(sidePanel.Background) : sidePanel.Background is SolidColorBrush, "La cola en tema opaco debe usar SolidColorBrush incluso con la transparencia activada.");
            Require(Ui.IsClay ? IsOpaqueClayBrush(playerPill.Background) : playerPill.Background is SolidColorBrush, "La cápsula del reproductor en tema opaco debe usar SolidColorBrush.");
            Require(Ui.IsClay ? IsOpaqueClayBrush(sidebarShell?.Background) : sidebarShell?.Background is SolidColorBrush, "La barra lateral en tema opaco debe usar SolidColorBrush.");
            VerifyClayAppearance(tinted: AlbumSurfacePage || ArtistSurfacePage, checkSidePanel: true, checkSettings: false);
            VerifyMinimalAppearance(checkSettings: false);
        }
        finally
        {
            queueVisible = originalQueue; lyricsVisible = originalLyrics;
            model.Settings.Transparency = originalTransparency;
            BuildSide(); UpdatePlaybackTransparency();
        }
    }

    private void VerifyMinimalAppearance(bool checkSettings)
    {
        if (!Ui.IsMinimal) return;
        static void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
        static IEnumerable<FrameworkElement> Walk(DependencyObject node)
        {
            if (node is FrameworkElement element) yield return element;
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(node); i++)
                foreach (var child in Walk(VisualTreeHelper.GetChild(node, i))) yield return child;
        }
        static double Contrast(global::Windows.UI.Color border, global::Windows.UI.Color background)
        {
            double alpha = border.A / 255d;
            static double Linear(double channel) => channel <= .04045 ? channel / 12.92 : Math.Pow((channel + .055) / 1.055, 2.4);
            static double Lum(double red, double green, double blue) => .2126 * Linear(red / 255) + .7152 * Linear(green / 255) + .0722 * Linear(blue / 255);
            double stroke = Lum(alpha * border.R + (1 - alpha) * background.R, alpha * border.G + (1 - alpha) * background.G, alpha * border.B + (1 - alpha) * background.B);
            double surface = Lum(background.R, background.G, background.B);
            return (Math.Max(stroke, surface) + .05) / (Math.Min(stroke, surface) + .05);
        }

        Require(SystemBackdrop == null && !ClayVisuals.HasAnyDropShadowInSubtree(root),
            "Lila Minimal usa un fondo de ventana o DropShadow.");
        foreach (var element in Walk(root))
        {
            Brush? brush = element switch { Control control => control.Background, Border border => border.Background, Panel panel => panel.Background, _ => null };
            Require(brush is not GlassBrush and not AcrylicBrush && element.Shadow == null,
                $"La superficie {element.Name}/{element.GetType().Name} usa cristal o ThemeShadow en Lila Minimal.");
        }
        Require(playerPill.CornerRadius == new CornerRadius(0) && playerPill.Margin == new Thickness(0)
            && Grid.GetRow(playerPill) == 1 && Math.Abs(playerPill.ActualWidth - root.ActualWidth) < 1,
            "La barra del reproductor Minimal no ocupa todo el ancho inferior.");
        Require(playerPill.BorderThickness.Top == MinimalVisuals.Pixel(playerPill)
            && sidebarShell?.BorderThickness.Right == MinimalVisuals.Pixel(root), "El marco Minimal perdió la línea de un píxel físico.");
        if (sidePanel.Visibility == Visibility.Visible)
            Require(Grid.GetColumn(sidePanel) == 2 && Grid.GetColumnSpan(sidePanel) == 1 && sidePanel.Margin == new Thickness(0)
                && sidePanel.BorderThickness.Left == MinimalVisuals.Pixel(sidePanel),
                "La cola o letra Minimal debe ocupar su propia columna.");
        if (AlbumSurfacePage || ArtistSurfacePage)
        {
            Require(playerPill.Background is SolidColorBrush bar && bar.Color == frameSurface.Color
                && sidebarShell?.Background == frameBackground
                && frameText.Color == ArtistThemes.Color(MinimalVisuals.TintedText)
                && frameEdge.Color == ArtistThemes.Color(MinimalVisuals.TintedLine)
                && topbarControlBorder.Color == ArtistThemes.Color(MinimalVisuals.TintedOutline)
                && queueAccent.Color == ArtistThemes.Color(MinimalVisuals.Dark.Accent), "El marco Minimal perdió el tinte o sus tokens.");
        }
        Require(search.BorderBrush is SolidColorBrush searchBorder && Contrast(searchBorder.Color, frameBackground.Color) >= 3,
            "El borde de búsqueda de Lila Minimal debe alcanzar 3:1.");
        if (!checkSettings) return;
        var cards = Walk(catalog).OfType<Button>().Where(card => card.Tag is string id && Themes.Ids.Contains(id)).ToArray();
        Require(cards.Length == Themes.Ids.Count, "Faltan tarjetas de tema en Personalización.");
        foreach (var card in cards)
            Require(card.BorderBrush is SolidColorBrush outline && Contrast(outline.Color, frameBackground.Color) >= 3
                && card.BorderThickness.Top == 1, "El borde de una tarjeta de tema no alcanza 3:1.");
    }

    private static bool IsOpaqueClayBrush(Brush? brush) => brush is SolidColorBrush { Color.A: 255 } ||
        brush is LinearGradientBrush gradient && gradient.GradientStops.All(stop => stop.Color.A == 255);

    private void VerifyClayAppearance(bool tinted, bool checkSidePanel, bool checkSettings, bool checkPlayback = false)
    {
        if (!Ui.IsClay) return;
        static void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
        static IEnumerable<FrameworkElement> WalkElements(DependencyObject rootNode)
        {
            if (rootNode is FrameworkElement fe) yield return fe;
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(rootNode); i++)
                foreach (var child in WalkElements(VisualTreeHelper.GetChild(rootNode, i))) yield return child;
        }
        Require(ClayVisuals.ActiveDropShadowCount > 0 && ClayVisuals.ActiveDropShadowCount <= ClayVisuals.MaxTotalShadows,
            $"El número de sombras clay debe estar acotado (actual={ClayVisuals.ActiveDropShadowCount}).");
        Require(ClayVisuals.HasDropShadow(playerPill) && ClayVisuals.IsShadowBehindTarget(playerPill),
            "Falta DropShadow detrás de playerPill o quedó por delante.");
        if (sidebarShell?.ActualWidth > 0)
            Require(ClayVisuals.HasDropShadow(sidebarShell) && ClayVisuals.IsShadowBehindTarget(sidebarShell),
                "Falta DropShadow detrás de sidebarShell o quedó por delante.");
        var expectedShadow = ClayVisuals.ShadowColor(tinted);
        Require(ClayVisuals.DropShadowColor(playerPill) == expectedShadow,
            $"La sombra de playerPill ({ClayVisuals.DropShadowColor(playerPill)}) no coincide con {(tinted ? "scrim" : "clay")} ({expectedShadow}).");
        if (checkSidePanel && sidePanel.Visibility == Visibility.Visible)
        {
            Require(ClayVisuals.HasDropShadow(sidePanel) && ClayVisuals.IsShadowBehindTarget(sidePanel),
                "Falta DropShadow detrás de sidePanel o quedó por delante.");
            Require(ClayVisuals.DropShadowColor(sidePanel) == expectedShadow,
                "La sombra de sidePanel no coincide con el modo/tinte actual.");
        }
        Require(!ClayVisuals.HasAnyDropShadowInSubtree(tracks),
            "Las filas de canciones nunca deben tener DropShadow en Lila Clay.");
        if (queuePanel != null)
            Require(!ClayVisuals.HasAnyDropShadowInSubtree(queuePanel),
                "Las filas de la cola nunca deben tener DropShadow en Lila Clay.");

        var sidePalette = ClayVisuals.EffectivePalette(tinted);
        var expectedBorder = ArtistThemes.Color(sidePalette.GlassBorder);
        Require(panelHairline.Color == expectedBorder, $"panelHairline ({panelHairline.Color}) debe usar GlassBorder ({expectedBorder}).");
        Require(playerHairline.Color == expectedBorder, $"playerHairline ({playerHairline.Color}) debe usar GlassBorder ({expectedBorder}).");
        Require(sidePanelButtonBorder.Color == expectedBorder, $"sidePanelButtonBorder ({sidePanelButtonBorder.Color}) debe usar GlassBorder ({expectedBorder}).");
        if (tinted && ThemeStartup.Light)
            Require(panelMuted.Color == ArtistThemes.Color(sidePalette.PanelMuted), "panelMuted teñido en claro debe usar la familia clay oscura.");
        Require(IsOpaqueClayBrush(playerPill.Background) && IsOpaqueClayBrush(sidePanel.Background) && IsOpaqueClayBrush(sidebarShell?.Background),
            "Las superficies principales de Lila Clay deben ser opacas.");

        var boundary = ArtistThemes.Color(ClayVisuals.EffectiveTokens(tinted).Boundary);
        Require(search.BorderBrush is SolidColorBrush searchBorder && searchBorder.Color == boundary &&
            search.BorderThickness.Left == ClayVisuals.Rim, "Falta el canto del hueco del buscador.");
        if (WalkElements(playerPill).OfType<Microsoft.UI.Xaml.Shapes.Rectangle>().FirstOrDefault(r => r.Name == "HorizontalTrackRect") is { } track)
            Require(track.Stroke is SolidColorBrush trackStroke && trackStroke.Color == boundary,
                "Falta el canto de la pista del reproductor.");
        var onAccentColor = ArtistThemes.Color(Ui.P.OnAccent);
        Require(root.Resources.TryGetValue("CheckBoxCheckGlyphForegroundChecked", out var cbGlyphObj) && cbGlyphObj is SolidColorBrush cbGlyph && cbGlyph.Color == onAccentColor,
            "CheckBoxCheckGlyphForegroundChecked debe usar OnAccent en Lila Clay.");
        Require(root.Resources.TryGetValue("RadioButtonCheckGlyphFill", out var rbGlyphObj) && rbGlyphObj is SolidColorBrush rbGlyph && rbGlyph.Color == onAccentColor,
            "RadioButtonCheckGlyphFill debe usar OnAccent en Lila Clay.");

        if (checkPlayback)
        {
            var expectedAccent = ArtistThemes.Color(Ui.P.Accent);
            var expectedRaised = ArtistThemes.Color(Ui.P.Raised);
            Require(root.Resources.TryGetValue("ToggleSwitchKnobFillOn", out var rootKnobObj) && rootKnobObj is SolidColorBrush rootKnob && rootKnob.Color == expectedRaised,
                "ToggleSwitchKnobFillOn debe usar Raised en Lila Clay.");
            var onSwitches = WalkElements(catalog).OfType<ToggleSwitch>().Where(sw => sw.IsOn).ToArray();
            Require(onSwitches.Length > 0, "Falta al menos un interruptor activado en Ajustes para verificar Lila Clay.");
            foreach (var sw in onSwitches)
            {
                foreach (string key in new[] { "ToggleSwitchKnobFillOn", "ToggleSwitchKnobFillOnPointerOver", "ToggleSwitchKnobFillOnPressed" })
                    Require(sw.Resources.TryGetValue(key, out var knobObj) && knobObj is SolidColorBrush knob && knob.Color == expectedRaised,
                        $"El botón del interruptor Clay ({key}) debe usar Raised.");
                var knobBounds = WalkElements(sw).OfType<Rectangle>().FirstOrDefault(r => r.Name == "SwitchKnobBounds");
                if (knobBounds?.Parent is Grid switchHost)
                {
                    int wellIndex = switchHost.Children.IndexOf(knobBounds) + 1;
                    var well = wellIndex > 0 && wellIndex < switchHost.Children.Count ? switchHost.Children[wellIndex] as Border : null;
                    Require(well?.Background is SolidColorBrush wellBg && wellBg.Color == expectedAccent,
                        "La pista del interruptor Clay activado debe usar Accent sólido.");
                }
            }
        }

        if (checkSettings)
        {
            var themeCards = WalkElements(catalog).OfType<Button>().Where(b => b.Tag is string id && Themes.Ids.Contains(id)).ToArray();
            Require(themeCards.Length == Themes.Ids.Count, "Faltan tarjetas de tema en Personalización.");
            foreach (var card in themeCards)
            {
                bool selected = card is ClayVisuals.ClayChoice { Selected: true };
                Require(ClayVisuals.HasDropShadow(card) != selected && ClayVisuals.IsShadowBehindTarget(card),
                    $"La tarjeta de tema {card.Tag} no tiene el relieve esperado.");
                Require(card.CornerRadius.TopLeft == ClayVisuals.ContainerRadius, $"La tarjeta de tema {card.Tag} no usa el radio de tarjeta.");
                Require(!selected || card.BorderBrush is SolidColorBrush cb && cb.Color == boundary,
                    $"A la tarjeta seleccionada {card.Tag} le falta el canto del hueco.");
                Require(card.FocusVisualPrimaryThickness.Left == 2 && card.FocusVisualMargin.Left == -5,
                    $"El anillo de foco de {card.Tag} tiene un grosor o separación incorrectos.");
            }
            var comingSoon = WalkElements(catalog).OfType<Border>().FirstOrDefault(b => AutomationProperties.GetAutomationId(b) == "clay-coming-soon");
            // The placeholder only fills a free slot of the four-card row; with four themes it is gone.
            if (Themes.Ids.Count < 4)
                Require(comingSoon != null && !ClayVisuals.HasDropShadow(comingSoon),
                    "La tarjeta no interactiva Próximamente no debe tener DropShadow.");
            else
                Require(comingSoon == null, "Con cuatro temas no debe aparecer la tarjeta Próximamente.");
        }
    }
}
