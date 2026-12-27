using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Graphics;
using Openfy.Windows.Services;

namespace Openfy.Windows.Views;

/// <summary>
/// The local studio draws the scene and its kinetic stack. The original Direct3D surface
/// and native lyric stack remain available if the studio cannot load.
/// </summary>
public sealed partial class PlayerWindow
{
    private static readonly FontFamily ScenesFont = new("ms-appx:///Assets/Fonts/Nunito-Black.ttf#Nunito Black");
    private Button? scenesToggle;
    private SceneStudioHost? sceneStudio;
    private bool studioFailed;
    private bool StudioVisible => sceneStudio?.Painted == true && ScenesOn && !hidden && !VideoStageOn;
    private bool StudioEditing => StudioVisible && sceneStudio?.MenuOpen == true;

    private void UpdateStudio()
    {
        if (!ScenesOn || hidden || VideoStageOn || released)
        {
            ReleaseStudio();
            studioFailed = false;
            return;
        }
        if (sceneStudio == null && !studioFailed && layer.Content is Grid page)
        {
            var host = sceneStudio = new SceneStudioHost(model, settings: false);
            host.Activity += PictureActivity;
            host.Escape += () => DispatcherQueue.TryEnqueue(Close);
            host.Changed += RefreshScenes;
            host.Failed += () => {
                if (sceneStudio != host) return;
                studioFailed = true;
                ReleaseStudio();
                RefreshScenes();
            };
            // Inside the scroll content so the HUD and picker receive input through
            // the empty cells of the native stage. Transport and close stay above it.
            host.Root.VerticalAlignment = VerticalAlignment.Top;
            host.Root.Height = Math.Max(1, rootElement.ActualHeight);
            page.Children.Insert(0, host.Root);
        }
        sceneStudio?.SetStage(true, ScenesLyrics, pictureIdle);
        sceneStudio?.Track();
        if (StudioVisible) surface?.Suspend();
    }

    private void ReleaseStudio()
    {
        if (sceneStudio == null) return;
        var old = sceneStudio;
        sceneStudio = null;
        if (layer.Content is Grid page) page.Children.Remove(old.Root);
        old.Dispose();
        if (!released && !hidden && !VideoStageOn) surface?.Resume();
    }
    private Grid? scenesHost;
    private StackPanel? scenesStack;
    private readonly TextBlock scenesPrev = new(), scenesNext = new();
    private readonly TextBlock scenesCurrent = new(), scenesLine = new();
    private readonly Canvas scenesIconCanvas = new() { Width = 24, Height = 24, RenderTransformOrigin = new global::Windows.Foundation.Point(.5, .5) };
    private readonly Viewbox scenesIconHost = new() { Visibility = Visibility.Collapsed, VerticalAlignment = VerticalAlignment.Center };
    private readonly StackPanel scenesRow = new() { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
    private readonly Border scenesBox = new();
    private List<KineticWord> scenesWords = [];
    private List<SceneSection> scenesSections = [new(0, 0, "aurora")];
    private string? scenesTrack, scenesShownScene, scenesShownIcon;
    private (int Line, int Word)? scenesShownWord;
    private bool scenesRendering;
    private ScenesPalette.Colors scenesColors = ScenesPalette.Resolve("aurora", null);

    private static global::Windows.UI.Color SceneColor(Vector3 c) => global::Windows.UI.Color.FromArgb(255, (byte)Math.Round(Math.Clamp(c.X, 0, 1) * 255), (byte)Math.Round(Math.Clamp(c.Y, 0, 1) * 255), (byte)Math.Round(Math.Clamp(c.Z, 0, 1) * 255));
    private bool ScenesOn => Full && model.Settings.BigPictureStyle == "scenes";
    /// <summary>Scenes with synced lyrics: the kinetic stack replaces the cover, title and lyrics column.</summary>
    private bool ScenesLyrics => ScenesOn && lyricsPane && model.Lyrics is { Status: "synced" };
    public string ScenesState => $"{(ScenesOn ? "scenes" : "classic")}:{scenesShownScene}:{scenesShownWord?.Line}:{scenesShownWord?.Word}";
    public string? ScenesIcon => scenesShownIcon;

    private void InitializeScenes(Grid root)
    {
        if (header is Grid top)
        {
            scenesToggle = Ui.IconButton("scenes", I18n.T("player.toggleBigPictureStyle"), () => {
                model.Settings.BigPictureStyle = ScenesOn ? "classic" : "scenes";
                model.NotifySettingsChanged(); _ = model.RunAsync(model.PersistAsync);
            }, 44, Fixed);
            Grid.SetColumn(scenesToggle, 2); top.Children.Add(scenesToggle);
        }
        foreach (var text in new[] { scenesPrev, scenesCurrent, scenesNext })
        {
            text.FontFamily = ScenesFont; text.FontWeight = FontWeights.Black; text.TextWrapping = TextWrapping.NoWrap;
            text.TextLineBounds = TextLineBounds.Tight; text.Foreground = Ui.Brush("#F7F7FA");
        }
        // Same neighbour opacity as web and Android (.9): at 55 % they fell below 4.5:1 over the darkened scene.
        scenesPrev.Opacity = scenesNext.Opacity = .9;
        scenesIconHost.Child = scenesIconCanvas;
        scenesRow.Children.Add(scenesIconHost); scenesRow.Children.Add(scenesCurrent);
        scenesBox.Child = scenesRow; scenesBox.HorizontalAlignment = HorizontalAlignment.Left;
        scenesStack = new StackPanel { Spacing = 10, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Left };
        scenesStack.Children.Add(scenesPrev); scenesStack.Children.Add(scenesBox); scenesStack.Children.Add(scenesNext);
        ElementCompositionPreview.SetIsTranslationEnabled(scenesBox, true);
        scenesHost = new Grid { IsHitTestVisible = false, Visibility = Visibility.Collapsed };
        scenesHost.Children.Add(scenesStack);
        // Screen readers get the full sung line from a transparent TextBlock (it has an automation peer); the word-by-word stack stays out.
        scenesLine.Opacity = 0; scenesLine.IsHitTestVisible = false; scenesLine.TextWrapping = TextWrapping.Wrap; scenesLine.Width = 1;
        AutomationProperties.SetLiveSetting(scenesLine, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Off);
        scenesHost.Children.Add(scenesLine);
        AutomationProperties.SetAccessibilityView(scenesStack, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
        // Behind the page (its dock stays clickable) and above the swap chain.
        pictureCapture?.Children.Insert(0, scenesHost);
        model.LyricsChanged += RefreshScenes; model.ArtworkChanged += RefreshScenes; model.PropertyChanged += ScenesPropertyChanged;
        Ui.OnRelease(root, () => {
            model.LyricsChanged -= RefreshScenes; model.ArtworkChanged -= RefreshScenes; model.PropertyChanged -= ScenesPropertyChanged;
            StopScenesRendering(); ReleaseStudio();
        });
        RefreshScenes();
    }

    private void ScenesPropertyChanged(object? sender, System.ComponentModel.PropertyChangedEventArgs args)
    {
        if (args.PropertyName is nameof(model.Playing)) { UpdateScenesRendering(); UpdateScenesFrame(); }
        else if (args.PropertyName is nameof(model.Position) && !scenesRendering) UpdateScenesFrame();
    }

    /// <summary>Settings, lyrics or artwork changed: rebuild the words, sections and surface mode, then the layout.</summary>
    private void RefreshScenes()
    {
        if (!Full || released || scenesHost == null) return;
        if (VideoStageOn || hidden) { StopScenesRendering(); ReleaseStudio(); return; }
        bool on = ScenesOn;
        if (scenesToggle != null)
        {
            Ui.SetActive(scenesToggle, on, Fixed); AutomationProperties.SetName(scenesToggle, I18n.T("player.toggleBigPictureStyle"));
            // Colour alone is not the state: Narrator reads the current style as the item status.
            AutomationProperties.SetItemStatus(scenesToggle, I18n.T(on ? "settings.playbackAndAppearance.bigPictureStyleScenes" : "settings.playbackAndAppearance.bigPictureStyleClassic"));
        }
        UpdateStudio();
        // Keep the previous native scene renderer as recovery for an unavailable WebView2 runtime.
        surface?.SetSceneMode(on && studioFailed);
        if (StudioVisible)
        {
            StopScenesRendering();
            scenesHost.Visibility = Visibility.Collapsed;
            if (layoutWidth > 0) ApplyLayout(layoutWidth, layoutHeight);
            return;
        }
        string track = model.Current?.Key ?? "";
        scenesWords = ScenesLyrics ? Kinetic.Words(model.Lyrics!.Lines, track) : [];
        scenesSections = Kinetic.Sections(scenesWords, track);
        var cover = ScenesPalette.Sample(model.AmbientPixels) ?? ScenesPalette.Fallback(model.Palette);
        if (track != scenesTrack) { scenesTrack = track; scenesShownScene = null; scenesShownWord = null; }
        scenesHost.Visibility = ScenesLyrics ? Visibility.Visible : Visibility.Collapsed;
        coverForScenes = cover;
        if (layoutWidth > 0) ApplyLayout(layoutWidth, layoutHeight);
        UpdateScenesRendering(); UpdateScenesFrame(force: true);
    }
    private Vector3? coverForScenes;

    private void UpdateScenesRendering()
    {
        bool want = !StudioVisible && ScenesLyrics && model.Playing && !hidden && !released;
        if (want == scenesRendering) return;
        scenesRendering = want;
        if (want) CompositionTarget.Rendering += OnScenesRendering; else CompositionTarget.Rendering -= OnScenesRendering;
    }
    private void StopScenesRendering() { if (scenesRendering) { scenesRendering = false; CompositionTarget.Rendering -= OnScenesRendering; } }
    private void OnScenesRendering(object? sender, object args)
    {
        if (hidden || released) { StopScenesRendering(); return; }
        UpdateScenesFrame();
    }

    /// <summary>Applies the scene for the playing section and the three words on screen at the audible position.</summary>
    private void UpdateScenesFrame(bool force = false)
    {
        if (!Full || released || scenesHost == null || !ScenesOn || StudioVisible || hidden || VideoStageOn) return;
        double position = model.LivePosition;
        var section = Kinetic.SceneAt(scenesSections, position);
        if (force || section.Scene != scenesShownScene)
        {
            bool instant = scenesShownScene == null || !PictureMotion || !model.Playing;
            scenesShownScene = section.Scene;
            scenesColors = ScenesPalette.Resolve(section.Scene, coverForScenes);
            surface?.SetScene(section.Scene, instant);
            PaintScenesColors();
        }
        if (!ScenesLyrics) { surface?.SetSceneLook(scenesColors.Vignette, Vector3.Zero); return; }
        var stack = Kinetic.Stack(scenesWords, position);
        var shown = stack.Current is { } c ? (c.Line, c.Word) : ((int, int)?)null;
        if (!force && shown == scenesShownWord && SameNeighbours(stack)) return;
        bool entered = shown != scenesShownWord && stack.Current != null;
        scenesShownWord = shown;
        PaintScenesStack(stack, entered);
    }
    private (int, int)? scenesPrevShown, scenesNextShown;
    private bool SameNeighbours(KineticStack stack)
        => (stack.Prev is { } p ? (p.Line, p.Word) : ((int, int)?)null) == scenesPrevShown && (stack.Next is { } n ? (n.Line, n.Word) : ((int, int)?)null) == scenesNextShown;

    private void PaintScenesColors()
    {
        var accent = SceneColor(scenesColors.Accent);
        scenesBox.Tag = accent;
    }

    private void PaintScenesStack(KineticStack stack, bool entered)
    {
        scenesPrevShown = stack.Prev is { } p ? (p.Line, p.Word) : null;
        scenesNextShown = stack.Next is { } n ? (n.Line, n.Word) : null;
        scenesPrev.Text = stack.Prev?.Text ?? ""; scenesNext.Text = stack.Next?.Text ?? "";
        var accent = scenesBox.Tag is global::Windows.UI.Color color ? color : SceneColor(scenesColors.Accent);
        scenesCurrent.Inlines.Clear(); scenesBox.Background = null; scenesBox.Padding = new Thickness(0); scenesCurrent.Foreground = Ui.Brush("#F7F7FA");
        scenesIconCanvas.Children.Clear(); scenesIconCanvas.RenderTransform = null; scenesIconHost.Visibility = Visibility.Collapsed; scenesShownIcon = null;
        if (stack.Current is { } word)
        {
            var accentBrush = new SolidColorBrush(accent);
            switch (word.Style)
            {
                case "accent": scenesCurrent.Foreground = accentBrush; break;
                case "icon":
                    scenesCurrent.Foreground = accentBrush;
                    if (word.Icon is { } iconName && Kinetic.LyricIcons.TryGetValue(iconName, out var glyph))
                    {
                        foreach (var data in glyph.Paths)
                        {
                            var path = (global::Microsoft.UI.Xaml.Shapes.Path)XamlReader.Load("<Path xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\" Data=\"F0 " + data + "\" />");
                            path.Fill = accentBrush;
                            scenesIconCanvas.Children.Add(path);
                        }
                        if (glyph.Tilt != 0) scenesIconCanvas.RenderTransform = new RotateTransform { Angle = glyph.Tilt };
                        scenesIconHost.Visibility = Visibility.Visible;
                        scenesShownIcon = iconName;
                    }
                    break;
                case "box": scenesBox.Background = accentBrush; scenesCurrent.Foreground = Ui.Brush(ScenesPalette.BoxInk); break;
            }
            scenesCurrent.Inlines.Add(new Run { Text = word.Text });
            scenesLine.Text = model.Lyrics?.Lines[word.Line].Text ?? word.Text;
        }
        scenesBox.Visibility = stack.Current == null ? Visibility.Collapsed : Visibility.Visible;
        LayoutScenesStack();
        if (entered) AnimateScenesEntrance();
    }

    /// <summary>Current word ≈ 26.5 % of the height as font size (≈ 20 % visible ink, like the web), shrunk to fit the left half.</summary>
    private void LayoutScenesStack()
    {
        if (scenesStack == null || layoutWidth <= 0) return;
        double width = layoutWidth, height = layoutHeight;
        double left = Math.Clamp(width * .082, 24, 156), available = width * .5 - left;
        // The bottom keeps clear of the compact song line and the dock (Puerta 2).
        scenesStack.Margin = new Thickness(left, height * .14, 0, Math.Max(height * .26, 230));
        double size = height * .265;
        void ApplySize(double fontSize)
        {
            scenesCurrent.FontSize = fontSize;
            if (scenesIconHost.Visibility == Visibility.Visible)
            {
                scenesIconHost.Width = scenesIconHost.Height = fontSize * .72;
                scenesIconHost.Margin = new Thickness(0, 0, fontSize * .17, 0);
            }
        }
        ApplySize(size);
        bool box = scenesBox.Background != null;
        scenesBox.Padding = box ? new Thickness(size * .16, size * .06, size * .16, size * .1) : new Thickness(0);
        scenesBox.CornerRadius = new CornerRadius(box ? size * .12 : 0);
        scenesBox.Measure(new global::Windows.Foundation.Size(double.PositiveInfinity, double.PositiveInfinity));
        if (scenesBox.DesiredSize.Width > available && scenesBox.DesiredSize.Width > 0)
        {
            size *= available / scenesBox.DesiredSize.Width;
            ApplySize(size);
            if (box) { scenesBox.Padding = new Thickness(size * .16, size * .06, size * .16, size * .1); scenesBox.CornerRadius = new CornerRadius(size * .12); }
            scenesBox.Measure(new global::Windows.Foundation.Size(double.PositiveInfinity, double.PositiveInfinity));
        }
        scenesPrev.FontSize = scenesNext.FontSize = Math.Max(14, size * .28);
        // Local darkening behind the whole stack keeps every word ≥ 4.5:1 (vertical centre, right edge, highlight ceiling).
        // Like the web: the widest of the three words (the previous one ×1.16 for its shrink), or the full column when still.
        scenesPrev.Measure(new global::Windows.Foundation.Size(double.PositiveInfinity, double.PositiveInfinity));
        scenesNext.Measure(new global::Windows.Foundation.Size(double.PositiveInfinity, double.PositiveInfinity));
        double widest = Math.Max(scenesBox.DesiredSize.Width, Math.Max(scenesPrev.DesiredSize.Width * 1.16, scenesNext.DesiredSize.Width));
        double right = (left + (PictureMotion ? Math.Min(available, widest) : available)) / width + .025;
        surface?.SetSceneLook(scenesColors.Vignette, new Vector3(.5f, (float)right, PictureMotion ? .36f : .32f));
    }

    private void AnimateScenesEntrance()
    {
        if (!PictureMotion)
        {
            // Reduced motion: the three words swap with a 120 ms opacity fade only, no rise or scale.
            foreach (var element in new UIElement[] { scenesPrev, scenesBox, scenesNext })
            {
                var still = ElementCompositionPreview.GetElementVisual(element);
                var dissolve = still.Compositor.CreateScalarKeyFrameAnimation(); dissolve.Duration = TimeSpan.FromMilliseconds(120);
                dissolve.InsertKeyFrame(0, 0); dissolve.InsertKeyFrame(1, 1);
                still.StartAnimation("Opacity", dissolve);
            }
            return;
        }
        var visual = ElementCompositionPreview.GetElementVisual(scenesBox);
        var compositor = visual.Compositor;
        visual.CenterPoint = new Vector3(0, (float)(scenesBox.ActualHeight / 2), 0);
        var duration = TimeSpan.FromMilliseconds(Kinetic.WordInMs);
        var ease = compositor.CreateCubicBezierEasingFunction(new Vector2(.2f, .9f), new Vector2(.2f, 1));
        var rise = compositor.CreateVector3KeyFrameAnimation(); rise.Target = "Translation"; rise.Duration = duration;
        rise.InsertKeyFrame(0, new Vector3(0, 12, 0)); rise.InsertKeyFrame(1, Vector3.Zero, ease);
        var scale = compositor.CreateVector3KeyFrameAnimation(); scale.Duration = duration;
        scale.InsertKeyFrame(0, new Vector3(.92f, .92f, 1)); scale.InsertKeyFrame(1, Vector3.One, ease);
        visual.StartAnimation("Translation", rise); visual.StartAnimation("Scale", scale);
    }

    /// <summary>Exercise the previous three-background D3D recovery path after checking the shared studio.</summary>
    private async Task<object> VerifyFallbackScenesAsync(string directory)
    {
        void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
        async Task Until(Func<bool> condition, string message, int milliseconds = 10000) {
            long start = Environment.TickCount64;
            while (!condition() && Environment.TickCount64 - start < milliseconds) { model.Tick(); await Task.Delay(40); }
            Require(condition(), message);
        }
        var steps = new Dictionary<string, object?>();
        Require(Full, "La comprobación de Escenas necesita la pantalla completa.");
        studioFailed = true;
        surface?.SetSceneMode(true);
        // Without a cached bytecode the scene shader compiles in the background for 10–15 s.
        await Until(() => ReactiveSurface.ScenesAvailable || ReactiveSurface.ScenesFailure != null, "La superficie Direct3D no se inicializó.", 60000);
        Require(ReactiveSurface.ScenesAvailable, "El shader de escenas no compiló: " + ReactiveSurface.ScenesFailure);
        model.Settings.BigPictureStyle = "scenes"; model.NotifySettingsChanged();
        await Until(() => !model.LyricsPending, "La letra de la prueba no terminó de cargarse.");
        Require(model.Lyrics is { Status: "synced" }, "La canción de prueba no tiene letra sincronizada.");
        // Paused, so the audible position stays on the third line while the layout settles.
        model.Engine.Pause(); await model.SeekAsync(2.05); await Task.Delay(Immersive.LayoutMilliseconds + 400); model.Tick();
        await Until(() => scenesShownWord is { Line: 2 }, "La pila no mostró el verso 3 a los 2 s: " + ScenesState);
        Require(surface?.SceneMode == true, "La superficie no pasó al modo escena.");
        Require(scenesHost?.Visibility == Visibility.Visible && layout == Immersive.Cover, "Escenas no ocultó la portada y la columna de letra.");
        Require(scenesCurrent.FontSize >= layoutHeight * .15, $"La palabra actual es demasiado pequeña ({scenesCurrent.FontSize:0} px).");
        Require(pictureInfoView?.Visibility == Visibility.Visible && pictureArtView?.Visibility == Visibility.Collapsed && title.FontSize <= 18, "Escenas no dejó la línea compacta de la canción.");
        var line = (pictureInfoSlot ?? info)!.TransformToVisual(rootElement).TransformPoint(default); var stackTop = scenesBox.TransformToVisual(rootElement).TransformPoint(default);
        Require(line.Y >= stackTop.Y + scenesBox.ActualHeight, "La línea compacta de la canción se solapa con la pila.");
        string first = scenesShownScene!;
        steps["first"] = new { state = ScenesState, icon = ScenesIcon, fontSize = scenesCurrent.FontSize, capture = await CaptureAsync(Path.Combine(directory, "scenes-first.png")) };
        await model.SeekAsync(9.5); model.Tick();
        await Until(() => scenesShownScene != first, "La escena no cambió en la sección siguiente: " + ScenesState);
        await Task.Delay(Kinetic.SceneFadeMs + 200);
        steps["section"] = new { state = ScenesState, icon = ScenesIcon, capture = await CaptureAsync(Path.Combine(directory, "scenes-section.png")) };
        model.Settings.BigPictureStyle = "classic"; model.NotifySettingsChanged();
        await Until(() => layout == Immersive.Split && surface?.SceneMode == false, "Volver a Clásico no restauró el diseño dividido.");
        await Task.Delay(Immersive.LayoutMilliseconds + 200);
        steps["classic"] = new { state = ScenesState, capture = await CaptureAsync(Path.Combine(directory, "scenes-classic.png")) };
        return steps;
    }
}
