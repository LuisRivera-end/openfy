using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Effects;
using Microsoft.Graphics.Canvas.Text;
using Microsoft.Graphics.Canvas.UI.Composition;
using Microsoft.Graphics.DirectX;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Openfy.Core;
using Openfy.Windows.Services;
using Windows.Foundation;

namespace Openfy.Windows.Views;

internal enum LyricGlowLevel
{
    None = 0,
    Soft = 1,
    Peak = 2
}

/// <summary>
/// Two-layer pre-baked Win2D Gaussian bloom rendered via <see cref="CanvasComposition"/> strictly
/// behind a XAML <see cref="TextBlock"/>. Avoids <see cref="TextBlock.GetAlphaMask"/> (which leaks
/// WinUI alpha-mask surfaces whenever a word's animated <see cref="Microsoft.UI.Xaml.Media.LinearGradientBrush"/>
/// mutates on frame ticks) and avoids XAML <c>CanvasImageSource</c> cleanup hazards.
/// </summary>
internal sealed class LyricGlow : IDisposable
{
    private sealed class GraphicsEntry(CanvasDevice device, CompositionGraphicsDevice graphics)
    {
        public CanvasDevice Device { get; set; } = device;
        public CompositionGraphicsDevice Graphics { get; } = graphics;
    }

    private static readonly global::Windows.UI.Color Transparent = global::Windows.UI.Color.FromArgb(0, 0, 0, 0);
    private static readonly ConditionalWeakTable<Compositor, GraphicsEntry> GraphicsCache = new();

    private readonly record struct BakeSpec(
        string Text,
        string Font,
        float Size,
        ushort Weight,
        global::Windows.UI.Text.FontStyle Style,
        int Spacing,
        float LineHeight,
        TextAlignment Alignment,
        TextWrapping Wrapping,
        float Width,
        float Height,
        global::Windows.UI.Color Color);

    private readonly Border layer;
    private readonly float softSigma, peakSigma, softPad, peakPad;
    private readonly float softOpacity, peakSoftOpacity, peakCoreOpacity;
    private global::Windows.UI.Color color;
    private bool enabled = true;
    private bool animate = true;
    private LyricGlowLevel level = LyricGlowLevel.None;
    private bool disposed;
    private int releaseEpoch;

    private ContainerVisual? container;
    private SpriteVisual? softSprite, peakSprite;
    private CompositionSurfaceBrush? softBrush, peakBrush;
    private CompositionMaskBrush? softMask, peakMask;
    private CompositionLinearGradientBrush? softReveal, peakReveal;
    // Left-to-right reveal of the bloom in text-width fractions; null shows the whole word.
    private float? revealEdge;
    private float revealFeather;
    private CompositionDrawingSurface? softSurface, peakSurface;
    private CompositionScopedBatch? fadeBatch;
    private TypedEventHandler<object, CompositionBatchCompletedEventArgs>? fadeCompleted;
    private BakeSpec? bakedSpec;

    private readonly RoutedEventHandler loadedHandler, unloadedHandler;
    private readonly SizeChangedEventHandler sizeHandler;

    public Grid Host { get; }
    public TextBlock Text { get; }

    public LyricGlow(
        TextBlock text,
        global::Windows.UI.Color color,
        bool enhanced = false,
        bool lightBackground = false,
        bool compact = false)
    {
        Text = text;
        this.color = color;
        float softBlur = compact ? 11f : enhanced ? 20f : 15f;
        float peakBlur = compact ? 5f : enhanced ? 8f : 6f;
        softSigma = softBlur * 0.5f;
        peakSigma = peakBlur * 0.5f;
        softPad = MathF.Ceiling(softSigma * 3f);
        peakPad = MathF.Ceiling(peakSigma * 3f);
        softOpacity = lightBackground ? 0.26f : enhanced ? 0.42f : 0.34f;
        peakSoftOpacity = lightBackground ? 0.56f : enhanced ? 0.88f : 0.76f;
        peakCoreOpacity = lightBackground ? 0.44f : enhanced ? 0.74f : 0.62f;

        layer = new Border { IsHitTestVisible = false };
        Host = new Grid { Children = { layer, text } };

        loadedHandler = (_, _) => SyncAndApply(snap: true);
        unloadedHandler = (_, _) => OnLayerUnloaded();
        sizeHandler = (_, _) => SyncAndApply(snap: true);
        text.Loaded += loadedHandler;
        text.SizeChanged += sizeHandler;
        layer.Loaded += loadedHandler;
        layer.Unloaded += unloadedHandler;
        Ui.OnRelease(layer, Dispose);
    }

    public void Configure(global::Windows.UI.Color nextColor, bool nextEnabled)
    {
        if (disposed) return;
        bool colorChanged = color != nextColor;
        color = nextColor;
        if (colorChanged && (!nextEnabled || level == LyricGlowLevel.None))
            ReleaseBaked();

        enabled = nextEnabled;
        if (!enabled)
        {
            ApplyOpacities(0f, 0f, snap: true);
            return;
        }
        if (level != LyricGlowLevel.None && (colorChanged || container == null))
            SyncAndApply(snap: true);
    }

    public void SetLevel(LyricGlowLevel nextLevel, bool nextAnimate)
    {
        if (disposed) return;
        if (level == nextLevel && animate == nextAnimate) return;
        level = nextLevel;
        animate = nextAnimate;
        if (!enabled)
        {
            ApplyOpacities(0f, 0f, snap: true);
            return;
        }
        SyncAndApply(snap: !nextAnimate);
    }

    /// <summary>
    /// Follows the word's fill: only the part left of <paramref name="edge"/> (fraction of the text width)
    /// blooms, feathered by <paramref name="feather"/>. Moves composition gradient points only, so it
    /// allocates nothing per frame. Null reveals the whole word.
    /// </summary>
    public void SetReveal(float? edge, float feather = 0.08f)
    {
        if (disposed) return;
        if (edge is { } e && e >= 1f + feather) edge = null;
        if (revealEdge is { } prev && edge is { } next && MathF.Abs(prev - next) < 0.002f && revealFeather == feather) return;
        if (revealEdge == null && edge == null) return;
        revealEdge = edge;
        revealFeather = feather;
        ApplyReveal();
    }

    private void ApplyReveal()
    {
        if (bakedSpec is not { } spec) return;
        ApplyReveal(softReveal, softPad, softSigma, spec.Width);
        ApplyReveal(peakReveal, peakPad, peakSigma, spec.Width);
    }

    private void ApplyReveal(CompositionLinearGradientBrush? gradient, float pad, float sigma, float width)
    {
        if (gradient == null) return;
        if (revealEdge is not { } edge)
        {
            // Opaque across the whole sprite: the ramp sits past its right edge.
            float beyond = width + pad * 2f + 1f;
            gradient.StartPoint = new Vector2(beyond, 0f);
            gradient.EndPoint = new Vector2(beyond + 1f, 0f);
            return;
        }
        float x = pad + edge * width;
        float half = MathF.Max(1f, revealFeather * width + sigma);
        gradient.StartPoint = new Vector2(x - half, 0f);
        gradient.EndPoint = new Vector2(x + half, 0f);
    }

    private static (CompositionLinearGradientBrush Gradient, CompositionMaskBrush Mask) CreateRevealBrush(
        Compositor compositor, CompositionSurfaceBrush source)
    {
        var gradient = compositor.CreateLinearGradientBrush();
        gradient.MappingMode = CompositionMappingMode.Absolute;
        gradient.ExtendMode = CompositionGradientExtendMode.Clamp;
        gradient.ColorStops.Add(compositor.CreateColorGradientStop(0f, global::Windows.UI.Color.FromArgb(255, 255, 255, 255)));
        gradient.ColorStops.Add(compositor.CreateColorGradientStop(1f, Transparent));
        var mask = compositor.CreateMaskBrush();
        mask.Source = source;
        mask.Mask = gradient;
        return (gradient, mask);
    }

    private static void DisposeReveal(ref CompositionMaskBrush? mask, ref CompositionLinearGradientBrush? gradient)
    {
        if (mask != null) { mask.Source = null; mask.Mask = null; mask.Dispose(); mask = null; }
        if (gradient != null)
        {
            foreach (var stop in gradient.ColorStops) stop.Dispose();
            gradient.ColorStops.Clear();
            gradient.Dispose();
            gradient = null;
        }
    }

    private void SyncAndApply(bool snap)
    {
        if (disposed) return;
        if (!enabled || level == LyricGlowLevel.None)
        {
            ApplyOpacities(0f, 0f, snap);
            return;
        }
        if (!EnsureBaked()) return;
        var (targetSoft, targetPeak) = level switch
        {
            LyricGlowLevel.Soft => (softOpacity, 0f),
            LyricGlowLevel.Peak => (peakSoftOpacity, peakCoreOpacity),
            _ => (0f, 0f)
        };
        ApplyOpacities(targetSoft, targetPeak, snap);
    }

    private static CompositionGraphicsDevice GetGraphicsDevice(Compositor compositor, CanvasDevice device)
    {
        if (GraphicsCache.TryGetValue(compositor, out var entry))
        {
            if (entry.Device != device)
            {
                CanvasComposition.SetCanvasDevice(entry.Graphics, device);
                entry.Device = device;
            }
            return entry.Graphics;
        }
        var created = CanvasComposition.CreateCompositionGraphicsDevice(compositor, device);
        GraphicsCache.AddOrUpdate(compositor, new GraphicsEntry(device, created));
        return created;
    }

    private bool EnsureBaked()
    {
        if (!layer.IsLoaded || !Text.IsLoaded) return false;
        double actualW = Text.ActualWidth;
        double actualH = Text.ActualHeight;
        string content = Text.Text;
        if (actualW <= 0 || actualH <= 0 || string.IsNullOrWhiteSpace(content)) return false;

        var spec = new BakeSpec(
            content,
            ResolveCanvasFontFamily(Text),
            (float)Text.FontSize,
            Text.FontWeight.Weight,
            Text.FontStyle,
            Text.CharacterSpacing,
            (float)Text.LineHeight,
            Text.TextAlignment,
            Text.TextWrapping,
            (float)Math.Round(actualW, 1),
            (float)Math.Round(actualH, 1),
            color);

        if (bakedSpec is { } current && current.Equals(spec) && container != null)
            return true;

        ReleaseBaked();

        var layerVisual = ElementCompositionPreview.GetElementVisual(layer);
        var compositor = layerVisual.Compositor;
        CanvasDevice? device = null;
        try
        {
            device = CanvasDevice.GetSharedDevice();
            var graphics = GetGraphicsDevice(compositor, device);

            using var layout = BuildLayout(device, spec);
            using var cmd = new CanvasCommandList(device);
            using (var cds = cmd.CreateDrawingSession())
                cds.DrawTextLayout(layout, 0f, 0f, spec.Color);

            float softTexW = MathF.Ceiling(spec.Width + softPad * 2f);
            float softTexH = MathF.Ceiling(spec.Height + softPad * 2f);
            softSurface = graphics.CreateDrawingSurface(
                new Size(softTexW, softTexH),
                DirectXPixelFormat.B8G8R8A8UIntNormalized,
                DirectXAlphaMode.Premultiplied);
            using (var softBlurEffect = new GaussianBlurEffect
            {
                Source = cmd,
                BlurAmount = softSigma,
                BorderMode = EffectBorderMode.Soft,
                Optimization = EffectOptimization.Balanced
            })
            using (var sds = CanvasComposition.CreateDrawingSession(softSurface, new Rect(0, 0, softTexW, softTexH), 96f))
            {
                sds.Clear(Transparent);
                sds.Transform = Matrix3x2.CreateTranslation(softPad, softPad);
                sds.DrawImage(softBlurEffect);
            }

            float peakTexW = MathF.Ceiling(spec.Width + peakPad * 2f);
            float peakTexH = MathF.Ceiling(spec.Height + peakPad * 2f);
            peakSurface = graphics.CreateDrawingSurface(
                new Size(peakTexW, peakTexH),
                DirectXPixelFormat.B8G8R8A8UIntNormalized,
                DirectXAlphaMode.Premultiplied);
            using (var peakBlurEffect = new GaussianBlurEffect
            {
                Source = cmd,
                BlurAmount = peakSigma,
                BorderMode = EffectBorderMode.Soft,
                Optimization = EffectOptimization.Balanced
            })
            using (var pds = CanvasComposition.CreateDrawingSession(peakSurface, new Rect(0, 0, peakTexW, peakTexH), 96f))
            {
                pds.Clear(Transparent);
                pds.Transform = Matrix3x2.CreateTranslation(peakPad, peakPad);
                pds.DrawImage(peakBlurEffect);
            }

            softBrush = compositor.CreateSurfaceBrush(softSurface);
            softBrush.Stretch = CompositionStretch.Fill;
            (softReveal, softMask) = CreateRevealBrush(compositor, softBrush);
            softSprite = compositor.CreateSpriteVisual();
            softSprite.Brush = softMask;
            softSprite.Size = new Vector2(softTexW, softTexH);
            softSprite.Offset = new Vector3(-softPad, -softPad, 0f);
            softSprite.Opacity = 0f;

            peakBrush = compositor.CreateSurfaceBrush(peakSurface);
            peakBrush.Stretch = CompositionStretch.Fill;
            (peakReveal, peakMask) = CreateRevealBrush(compositor, peakBrush);
            peakSprite = compositor.CreateSpriteVisual();
            peakSprite.Brush = peakMask;
            peakSprite.Size = new Vector2(peakTexW, peakTexH);
            peakSprite.Offset = new Vector3(-peakPad, -peakPad, 0f);
            peakSprite.Opacity = 0f;

            container = compositor.CreateContainerVisual();
            container.Size = new Vector2(spec.Width, spec.Height);
            container.Children.InsertAtTop(softSprite);
            container.Children.InsertAtTop(peakSprite);
            ElementCompositionPreview.SetElementChildVisual(layer, container);
            bakedSpec = spec;
            ApplyReveal();
            return true;
        }
        catch (Exception ex) when (ex is COMException or ArgumentException || device?.IsDeviceLost(ex.HResult) == true)
        {
            if (GraphicsCache.TryGetValue(compositor, out var stale) && (device == null || device.IsDeviceLost(ex.HResult)))
            {
                GraphicsCache.Remove(compositor);
                try { stale.Graphics.Dispose(); } catch { }
            }
            ReleaseBaked();
            SessionLog.Write("lyrics.glow", "bake-failed", error: ex);
            return false;
        }
    }

    private static CanvasTextLayout BuildLayout(CanvasDevice device, BakeSpec spec)
    {
        var format = CreateTextFormat(spec);
        float layoutW = spec.Alignment == TextAlignment.Left ? spec.Width + 1.5f : spec.Width;
        var layout = new CanvasTextLayout(device, spec.Text, format, layoutW, spec.Height);
        try
        {
            ApplyTracking(layout, spec);
            if (spec.LineHeight > 0f)
            {
                var metrics = layout.LineMetrics;
                if (metrics.Length > 0 && spec.LineHeight > metrics[0].Height + 0.25f)
                {
                    format.LineSpacingMode = CanvasLineSpacingMode.Uniform;
                    format.LineSpacing = spec.LineHeight;
                    format.LineSpacingBaseline = spec.LineHeight - (metrics[0].Height - metrics[0].Baseline);
                    var spaced = new CanvasTextLayout(device, spec.Text, format, layoutW, spec.Height);
                    ApplyTracking(spaced, spec);
                    layout.Dispose();
                    layout = spaced;
                }
            }
            format.Dispose();
            return layout;
        }
        catch
        {
            layout.Dispose();
            format.Dispose();
            throw;
        }
    }

    private static CanvasTextFormat CreateTextFormat(BakeSpec spec) => new()
    {
        FontFamily = spec.Font,
        FontSize = spec.Size,
        FontWeight = new global::Windows.UI.Text.FontWeight { Weight = spec.Weight },
        FontStyle = spec.Style,
        HorizontalAlignment = spec.Alignment switch
        {
            TextAlignment.Center => CanvasHorizontalAlignment.Center,
            TextAlignment.Right => CanvasHorizontalAlignment.Right,
            _ => CanvasHorizontalAlignment.Left
        },
        VerticalAlignment = CanvasVerticalAlignment.Top,
        WordWrapping = spec.Wrapping == TextWrapping.NoWrap ? CanvasWordWrapping.NoWrap : CanvasWordWrapping.Wrap
    };

    private static void ApplyTracking(CanvasTextLayout layout, BakeSpec spec)
    {
        if (spec.Spacing == 0) return;
        float delta = (spec.Spacing / 1000f) * spec.Size;
        layout.SetCharacterSpacing(0, spec.Text.Length, 0f, delta, 0f);
    }

    private static string ResolveCanvasFontFamily(TextBlock text)
    {
        string? source = text.FontFamily?.Source;
        if (string.IsNullOrWhiteSpace(source)) return "Segoe UI Variable Text";
        if (source.StartsWith("ms-appx:///", StringComparison.OrdinalIgnoreCase))
        {
            string rest = source["ms-appx:///".Length..];
            int hash = rest.IndexOf('#');
            string rel = (hash >= 0 ? rest[..hash] : rest).TrimStart('/');
            string fragment = hash >= 0 ? rest[hash..] : "";
            string fullPath = Path.Combine(AppContext.BaseDirectory, rel.Replace('/', Path.DirectorySeparatorChar));
            if (File.Exists(fullPath))
                return new Uri(fullPath).AbsoluteUri + fragment;
        }
        return source;
    }

    private static void ApplyOpacity(SpriteVisual visual, float target, bool snap, CompositionEasingFunction? ease)
    {
        if (snap || ease == null)
        {
            visual.StopAnimation("Opacity");
            visual.Opacity = target;
            return;
        }
        using var anim = visual.Compositor.CreateScalarKeyFrameAnimation();
        anim.InsertKeyFrame(1f, target, ease);
        anim.Duration = TimeSpan.FromMilliseconds(140);
        visual.StartAnimation("Opacity", anim);
    }

    private void CancelFadeBatch()
    {
        if (fadeBatch == null) return;
        if (fadeCompleted != null) fadeBatch.Completed -= fadeCompleted;
        fadeCompleted = null;
        fadeBatch.Dispose();
        fadeBatch = null;
    }

    private void ApplyOpacities(float targetSoft, float targetPeak, bool snap)
    {
        int epoch = ++releaseEpoch;
        CancelFadeBatch();
        if (softSprite == null || peakSprite == null)
        {
            if (targetSoft <= 0f && targetPeak <= 0f) ReleaseBaked();
            return;
        }

        if (snap || !MotionUi.RichMotion)
        {
            ApplyOpacity(softSprite, targetSoft, snap: true, null);
            ApplyOpacity(peakSprite, targetPeak, snap: true, null);
            if (targetSoft <= 0f && targetPeak <= 0f) ReleaseBaked();
            return;
        }

        var compositor = softSprite.Compositor;
        if (targetSoft <= 0f && targetPeak <= 0f)
        {
            var batch = fadeBatch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
            fadeCompleted = (_, _) =>
            {
                if (!disposed && epoch == releaseEpoch && (!enabled || level == LyricGlowLevel.None))
                    ReleaseBaked();
            };
            batch.Completed += fadeCompleted;
            using (var ease = MotionTokens.EaseStandard(compositor))
            {
                ApplyOpacity(softSprite, 0f, snap: false, ease);
                ApplyOpacity(peakSprite, 0f, snap: false, ease);
            }
            batch.End();
            return;
        }

        using var easeIn = MotionTokens.EaseStandard(compositor);
        ApplyOpacity(softSprite, targetSoft, snap: false, easeIn);
        ApplyOpacity(peakSprite, targetPeak, snap: false, easeIn);
    }

    private void OnLayerUnloaded()
    {
        ++releaseEpoch;
        ReleaseBaked();
    }

    private void ReleaseBaked()
    {
        bakedSpec = null;
        CancelFadeBatch();
        if (container != null)
        {
            ElementCompositionPreview.SetElementChildVisual(layer, null);
        }
        if (softSprite != null) { softSprite.StopAnimation("Opacity"); softSprite.Brush = null; softSprite.Dispose(); softSprite = null; }
        if (peakSprite != null) { peakSprite.StopAnimation("Opacity"); peakSprite.Brush = null; peakSprite.Dispose(); peakSprite = null; }
        DisposeReveal(ref softMask, ref softReveal);
        DisposeReveal(ref peakMask, ref peakReveal);
        softBrush?.Dispose(); softBrush = null;
        peakBrush?.Dispose(); peakBrush = null;
        softSurface?.Dispose(); softSurface = null;
        peakSurface?.Dispose(); peakSurface = null;
        container?.Dispose(); container = null;
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        ++releaseEpoch;
        Text.Loaded -= loadedHandler;
        Text.SizeChanged -= sizeHandler;
        layer.Loaded -= loadedHandler;
        layer.Unloaded -= unloadedHandler;
        ReleaseBaked();
    }
}

/// <summary>Hosts a line <see cref="TextBlock"/> with a backing <see cref="LyricGlow"/> layer.</summary>
internal sealed partial class LyricSlot : Grid
{
    public TextBlock Text { get; }
    public LyricGlow Glow { get; }

    public LyricSlot(
        TextBlock text,
        global::Windows.UI.Color color,
        bool enhanced = false,
        bool lightBackground = false,
        bool compact = false)
    {
        Text = text;
        Glow = new LyricGlow(text, color, enhanced, lightBackground, compact);
        Children.Add(Glow.Host);
    }
}
