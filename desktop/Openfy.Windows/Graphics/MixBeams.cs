using System.Numerics;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Openfy.Core;
using Windows.UI;

namespace Openfy.Windows.Graphics;

/// <summary>
/// Soft light beams and a dark veil over the Big Picture background while an AutoMix/Crossfade mix plays.
/// Composition only: the rotations run on the compositor, so no CPU work per frame. Shown only during the mix.
/// </summary>
public sealed class MixBeams : IDisposable
{
    private readonly Grid host;
    private readonly Compositor compositor;
    private readonly ContainerVisual container;
    private readonly SpriteVisual veil;
    private readonly SpriteVisual[] beams;
    // Two beams rise from the bottom-left corner and two fall from the top-right one, like stage spotlights.
    private static readonly (bool FromBottomLeft, float Angle, double PeriodSeconds, float Thickness)[] Layout =
        [(true, -38f, 7.0, 0.22f), (true, -62f, 9.5, 0.16f), (false, 142f, 8.2, 0.2f), (false, 118f, 11.0, 0.14f)];
    private const float Swing = 18f;
    private CompositionScopedBatch? hideBatch;
    private bool shown, disposed;

    public MixBeams()
    {
        host = new Grid { IsHitTestVisible = false };
        compositor = ElementCompositionPreview.GetElementVisual(host).Compositor;
        container = compositor.CreateContainerVisual();
        container.Opacity = 0; container.IsVisible = false;
        veil = compositor.CreateSpriteVisual();
        veil.Brush = compositor.CreateColorBrush(Color.FromArgb((byte)Math.Round(MixScene.VeilOpacity * 255), 0, 0, 0));
        container.Children.InsertAtTop(veil);
        byte alpha = (byte)Math.Round(MixScene.BeamAlpha * 255);
        beams = new SpriteVisual[Layout.Length];
        for (int i = 0; i < Layout.Length; i++) {
            var brush = compositor.CreateLinearGradientBrush();
            brush.StartPoint = new Vector2(0, 0); brush.EndPoint = new Vector2(0, 1);
            brush.ColorStops.Add(compositor.CreateColorGradientStop(0f, Color.FromArgb(0, 255, 255, 255)));
            brush.ColorStops.Add(compositor.CreateColorGradientStop(0.5f, Color.FromArgb(alpha, 255, 255, 255)));
            brush.ColorStops.Add(compositor.CreateColorGradientStop(1f, Color.FromArgb(0, 255, 255, 255)));
            var beam = compositor.CreateSpriteVisual();
            beam.Brush = brush; beam.AnchorPoint = new Vector2(0, 0.5f);
            beam.RotationAngleInDegrees = Layout[i].Angle;
            container.Children.InsertAtTop(beam);
            beams[i] = beam;
        }
        ElementCompositionPreview.SetElementChildVisual(host, container);
        host.SizeChanged += OnSizeChanged;
    }

    /// <summary>The element to place right above the ambient SwapChainPanel and below the content.</summary>
    public FrameworkElement Host => host;
    public bool Shown => shown;

    public void Show()
    {
        if (disposed || shown) return;
        shown = true;
        CancelHide();
        Resize(host.ActualWidth, host.ActualHeight);
        container.IsVisible = true;
        for (int i = 0; i < beams.Length; i++) {
            var swing = compositor.CreateScalarKeyFrameAnimation();
            swing.InsertKeyFrame(0f, Layout[i].Angle - Swing);
            swing.InsertKeyFrame(1f, Layout[i].Angle + Swing, compositor.CreateCubicBezierEasingFunction(new(0.45f, 0f), new(0.55f, 1f)));
            swing.Duration = TimeSpan.FromSeconds(Layout[i].PeriodSeconds);
            swing.DelayTime = TimeSpan.FromSeconds(i * 0.9);
            swing.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
            swing.Direction = AnimationDirection.Alternate;
            swing.IterationBehavior = AnimationIterationBehavior.Forever;
            beams[i].StartAnimation(nameof(Visual.RotationAngleInDegrees), swing);
        }
        Fade(1f);
    }

    public void Hide(bool immediate = false)
    {
        if (disposed || !shown) return;
        shown = false;
        CancelHide();
        if (immediate) { container.StopAnimation(nameof(Visual.Opacity)); container.Opacity = 0; Park(); return; }
        var batch = hideBatch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
        Fade(0f);
        batch.End();
        batch.Completed += (_, _) => { if (ReferenceEquals(hideBatch, batch)) { hideBatch = null; batch.Dispose(); if (!shown && !disposed) Park(); } };
    }

    public void Resize(double width, double height)
    {
        float w = (float)Math.Max(1, width), h = (float)Math.Max(1, height);
        veil.Size = new Vector2(w, h);
        float length = MathF.Sqrt(w * w + h * h) * 1.15f;
        for (int i = 0; i < beams.Length; i++) {
            beams[i].Size = new Vector2(length, Math.Max(80f, h * Layout[i].Thickness));
            beams[i].Offset = Layout[i].FromBottomLeft ? new Vector3(-w * 0.04f, h * 1.04f, 0) : new Vector3(w * 1.04f, -h * 0.04f, 0);
        }
    }

    private void OnSizeChanged(object sender, SizeChangedEventArgs args) => Resize(args.NewSize.Width, args.NewSize.Height);

    private void Fade(float to)
    {
        var fade = compositor.CreateScalarKeyFrameAnimation();
        fade.InsertKeyFrame(1f, to, compositor.CreateCubicBezierEasingFunction(new(0f, 0f), new(0.2f, 1f)));
        fade.Duration = TimeSpan.FromMilliseconds(MixScene.BeamsFadeMilliseconds);
        container.StartAnimation(nameof(Visual.Opacity), fade);
    }

    private void Park()
    {
        foreach (var beam in beams) beam.StopAnimation(nameof(Visual.RotationAngleInDegrees));
        container.IsVisible = false;
    }

    private void CancelHide()
    {
        if (hideBatch == null) return;
        var batch = hideBatch; hideBatch = null; batch.Dispose();
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        CancelHide();
        host.SizeChanged -= OnSizeChanged;
        ElementCompositionPreview.SetElementChildVisual(host, null);
        foreach (var beam in beams) { beam.StopAnimation(nameof(Visual.RotationAngleInDegrees)); beam.Dispose(); }
        veil.Dispose(); container.Dispose();
    }
}
