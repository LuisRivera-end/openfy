using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using Microsoft.Graphics.Canvas.Effects;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Openfy.Core;

namespace Openfy.Windows.Views;

/// <summary>
/// The pill's scrub state, after the web <c>filter: blur(8px); opacity: .22</c> on <c>.now-playing</c>:
/// a live copy of the cover and title is drawn through a Gaussian blur while the sharp original is hidden.
/// At rest the original is shown untouched and the copy is not drawn; transitions run on the DWM compositor.
/// </summary>
internal sealed class PlayerDetailsBlur : IDisposable
{
    private const string Amount = "Blur.BlurAmount";
    private const float Radius = 8, Padding = 3 * Radius, ScrubOpacity = .22f;
    private static readonly ConditionalWeakTable<Compositor, CompositionEffectFactory> Factories = new();
    private readonly Grid sharp, host;
    private readonly FrameworkElement details;
    private Visual? sharpVisual, hostVisual;
    private CompositionVisualSurface? surface;
    private CompositionSurfaceBrush? source;
    private CompositionEffectBrush? brush;
    private SpriteVisual? sprite;
    private InsetClip? clip;
    private bool initialized, failed, disposed;

    private PlayerDetailsBlur(Grid sharp, Grid host, FrameworkElement details)
    {
        this.sharp = sharp;
        this.host = host;
        this.details = details;
        details.Loaded += OnDetailsLoaded;
        if (details.IsLoaded) EnsureInitialized();
    }

    private void OnDetailsLoaded(object sender, RoutedEventArgs args) => EnsureInitialized();

    private static CompositionEffectFactory GetFactory(Compositor compositor)
    {
        if (Factories.TryGetValue(compositor, out var existing)) return existing;
        using var effect = new GaussianBlurEffect {
            Name = "Blur",
            BlurAmount = 0,
            BorderMode = EffectBorderMode.Soft,
            Optimization = EffectOptimization.Speed,
            Source = new CompositionEffectSourceParameter("Details")
        };
        var created = compositor.CreateEffectFactory(effect, [Amount]);
        Factories.AddOrUpdate(compositor, created);
        return created;
    }

    private bool EnsureInitialized()
    {
        if (initialized) return true;
        if (failed || disposed) return false;
        var visual = ElementCompositionPreview.GetElementVisual(details);
        var compositor = visual.Compositor;
        try
        {
            sharpVisual = ElementCompositionPreview.GetElementVisual(sharp);
            hostVisual = ElementCompositionPreview.GetElementVisual(host);
            clip = compositor.CreateInsetClip();
            hostVisual.Clip = clip;
            var factory = GetFactory(compositor);
            surface = compositor.CreateVisualSurface();
            surface.SourceVisual = visual;
            source = compositor.CreateSurfaceBrush(surface);
            source.Stretch = CompositionStretch.None;
            brush = factory.CreateBrush();
            brush.SetSourceParameter("Details", source);
            brush.Properties.InsertScalar(Amount, 0f);
            sprite = compositor.CreateSpriteVisual();
            sprite.Brush = brush;
            sprite.Opacity = 1f;
            sprite.IsVisible = false;
            ElementCompositionPreview.SetElementChildVisual(host, sprite);
            details.SizeChanged += Resize;
            initialized = true;
            SyncPlacement();
            return true;
        }
        catch (COMException error)
        {
            if (Factories.TryGetValue(compositor, out var stale))
            {
                Factories.Remove(compositor);
                stale.Dispose();
            }
            CleanupVisuals();
            failed = true;
            SessionLog.Write("playback.scrub-blur", "failed", error: error);
            return false;
        }
    }

    /// <summary>
    /// Wraps <paramref name="details"/> so its parent's opacity can hide the original without
    /// affecting the copy, and places the blurred copy in the same cell. Returns null when the
    /// effect cannot be created; the caller then fades the details without blur.
    /// </summary>
    public static PlayerDetailsBlur? Attach(Grid display, FrameworkElement details)
    {
        int index = display.Children.IndexOf(details);
        if (index < 0) return null;
        display.Children.RemoveAt(index);
        var sharp = new Grid { Children = { details } };
        var host = new Grid { IsHitTestVisible = false };
        display.Children.Insert(index, sharp);
        display.Children.Insert(index + 1, host);
        return new PlayerDetailsBlur(sharp, host, details);
    }

    public void Animate(bool active, TimeSpan duration, CompositionEasingFunction easing)
    {
        if (disposed) return;
        if (!EnsureInitialized())
        {
            sharpVisual ??= ElementCompositionPreview.GetElementVisual(sharp);
            using var fallbackFade = sharpVisual.Compositor.CreateScalarKeyFrameAnimation();
            fallbackFade.InsertKeyFrame(1f, active ? ScrubOpacity : 1f, easing);
            fallbackFade.Duration = duration;
            sharpVisual.StartAnimation("Opacity", fallbackFade);
            return;
        }

        SyncPlacement();
        var compositor = sprite!.Compositor;
        if (active)
        {
            if (!sprite.IsVisible)
            {
                sprite.StopAnimation("Opacity");
                brush!.Properties.StopAnimation(Amount);
                sprite.Opacity = 1f;
                brush.Properties.InsertScalar(Amount, 0f);
                sprite.IsVisible = true;
            }
            // Hide the original on its composition visual: XAML stops rendering a subtree whose Opacity is 0,
            // which would leave the copy empty.
            sharpVisual!.Opacity = 0f;
        }
        else if (!sprite.IsVisible)
        {
            sharpVisual!.Opacity = 1f;
            return;
        }

        using var opacityAnim = compositor.CreateScalarKeyFrameAnimation();
        opacityAnim.InsertKeyFrame(1f, active ? ScrubOpacity : 1f, easing);
        opacityAnim.Duration = duration;

        using var blurAnim = compositor.CreateScalarKeyFrameAnimation();
        blurAnim.InsertKeyFrame(1f, active ? Radius : 0f, easing);
        blurAnim.Duration = duration;

        sprite.StartAnimation("Opacity", opacityAnim);
        brush!.Properties.StartAnimation(Amount, blurAnim);
    }

    public void SetImmediate(bool active)
    {
        if (disposed) return;
        if (!active && !initialized)
        {
            if (sharpVisual != null)
            {
                sharpVisual.StopAnimation("Opacity");
                sharpVisual.Opacity = 1f;
            }
            else if (failed)
            {
                details.Opacity = 1;
            }
            return;
        }
        if (!EnsureInitialized())
        {
            if (sharpVisual != null)
            {
                sharpVisual.StopAnimation("Opacity");
                sharpVisual.Opacity = active ? ScrubOpacity : 1f;
            }
            else
            {
                details.Opacity = active ? ScrubOpacity : 1;
            }
            return;
        }

        SyncPlacement();
        sprite!.StopAnimation("Opacity");
        brush!.Properties.StopAnimation(Amount);
        if (active)
        {
            sharpVisual!.Opacity = 0f;
            sprite.IsVisible = true;
            sprite.Opacity = ScrubOpacity;
            brush.Properties.InsertScalar(Amount, Radius);
        }
        else
        {
            sprite.IsVisible = false;
            sprite.Opacity = 1f;
            brush.Properties.InsertScalar(Amount, 0f);
            sharpVisual!.Opacity = 1f;
        }
    }

    private void SyncPlacement()
    {
        if (disposed || !initialized) return;
        float w = (float)details.ActualWidth, h = (float)details.ActualHeight;
        if (w <= 0 || h <= 0) return;
        float offsetX = 0f, offsetY = 0f;
        if (details.IsLoaded && host.IsLoaded && details.XamlRoot != null && ReferenceEquals(details.XamlRoot, host.XamlRoot))
        {
            var origin = details.TransformToVisual(host).TransformPoint(default);
            offsetX = (float)origin.X;
            offsetY = (float)origin.Y;
        }
        var size = new Vector2(w + 2 * Padding, h + 2 * Padding);
        surface!.SourceOffset = new(-Padding, -Padding);
        surface.SourceSize = size;
        sprite!.Size = size;
        sprite.Offset = new(offsetX - Padding, offsetY - Padding, 0);
    }

    private void Resize(object sender, SizeChangedEventArgs? args) => SyncPlacement();

    private void CleanupVisuals()
    {
        details.SizeChanged -= Resize;
        if (sharpVisual != null)
        {
            sharpVisual.StopAnimation("Opacity");
            sharpVisual.Opacity = 1f;
        }
        if (hostVisual != null) hostVisual.Clip = null;
        clip?.Dispose();
        clip = null;
        ElementCompositionPreview.SetElementChildVisual(host, null);
        if (sprite != null)
        {
            sprite.StopAnimation("Opacity");
            sprite.Brush = null;
        }
        if (brush != null)
        {
            brush.Properties.StopAnimation(Amount);
            brush.Dispose();
            brush = null;
        }
        if (source != null) source.Surface = null;
        source?.Dispose();
        source = null;
        if (surface != null) surface.SourceVisual = null;
        surface?.Dispose();
        surface = null;
        sprite?.Dispose();
        sprite = null;
        sharpVisual = null;
        hostVisual = null;
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        details.Loaded -= OnDetailsLoaded;
        if (initialized) CleanupVisuals();
    }
}
