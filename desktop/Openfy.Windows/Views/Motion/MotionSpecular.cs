using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Color = Windows.UI.Color;

namespace Openfy.Windows.Views;

/// <summary>
/// GPU pointer-tracking specular spotlight/rim accent using <see cref="ElementCompositionPreview.GetPointerPositionPropertySet"/>.
/// Active only when <see cref="MotionUi.RichMotion"/> and <see cref="MotionUi.IsLiquid"/> are both enabled.
/// </summary>
internal static class MotionSpecular
{
    public static void Attach(FrameworkElement pointerTarget, UIElement overlayHost, float cornerRadius = 12f, float radius = 160f, byte peakAlpha = 0x2E)
    {
        bool hovered = false;
        bool initialized = false;
        SpriteVisual? sprite = null;
        CompositionRadialGradientBrush? brush = null;
        CompositionRoundedRectangleGeometry? clipGeo = null;
        CompositionGeometricClip? clip = null;
        ExpressionAnimation? centerExpr = null;
        ExpressionAnimation? sizeExpr = null;
        ExpressionAnimation? clipSizeExpr = null;

        static bool Active() => MotionUi.RichMotion && MotionUi.IsLiquid;

        void EnsureInitialized()
        {
            if (initialized || !Active()) return;
            initialized = true;
            var hostVisual = ElementCompositionPreview.GetElementVisual(overlayHost);
            var compositor = hostVisual.Compositor;
            var pointerProps = ElementCompositionPreview.GetPointerPositionPropertySet(pointerTarget);

            brush = compositor.CreateRadialGradientBrush();
            brush.MappingMode = CompositionMappingMode.Absolute;
            brush.EllipseRadius = new Vector2(radius, radius);
            brush.ColorStops.Add(compositor.CreateColorGradientStop(0f, Color.FromArgb(peakAlpha, 255, 255, 255)));
            brush.ColorStops.Add(compositor.CreateColorGradientStop(0.55f, Color.FromArgb((byte)(peakAlpha / 3), 255, 255, 255)));
            brush.ColorStops.Add(compositor.CreateColorGradientStop(1f, Color.FromArgb(0, 255, 255, 255)));

            centerExpr = compositor.CreateExpressionAnimation("Vector2(ptr.Position.X, ptr.Position.Y)");
            centerExpr.SetReferenceParameter("ptr", pointerProps);
            brush.StartAnimation("EllipseCenter", centerExpr);

            clipGeo = compositor.CreateRoundedRectangleGeometry();
            clipGeo.CornerRadius = new Vector2(cornerRadius, cornerRadius);
            clipSizeExpr = compositor.CreateExpressionAnimation("host.Size");
            clipSizeExpr.SetReferenceParameter("host", hostVisual);
            clipGeo.StartAnimation("Size", clipSizeExpr);
            clip = compositor.CreateGeometricClip(clipGeo);

            sprite = compositor.CreateSpriteVisual();
            sprite.Brush = brush;
            sprite.Clip = clip;
            sprite.Opacity = 0f;
            sizeExpr = compositor.CreateExpressionAnimation("host.Size");
            sizeExpr.SetReferenceParameter("host", hostVisual);
            sprite.StartAnimation("Size", sizeExpr);

            ElementCompositionPreview.SetElementChildVisual(overlayHost, sprite);
        }

        void Update(bool show)
        {
            if (show && Active())
            {
                EnsureInitialized();
                if (sprite == null) return;
                using var fade = sprite.Compositor.CreateScalarKeyFrameAnimation();
                fade.InsertKeyFrame(1f, 1f, MotionTokens.EaseStandard(sprite.Compositor));
                fade.Duration = TimeSpan.FromMilliseconds(160);
                sprite.StartAnimation("Opacity", fade);
            }
            else if (sprite != null)
            {
                using var fade = sprite.Compositor.CreateScalarKeyFrameAnimation();
                fade.InsertKeyFrame(1f, 0f, MotionTokens.EaseExit(sprite.Compositor));
                fade.Duration = TimeSpan.FromMilliseconds(180);
                sprite.StartAnimation("Opacity", fade);
            }
        }

        void ReleaseResources()
        {
            if (!initialized) return;
            initialized = false;
            try
            {
                ElementCompositionPreview.SetElementChildVisual(overlayHost, null);
                if (sprite != null)
                {
                    sprite.StopAnimation("Size");
                    sprite.StopAnimation("Opacity");
                    sprite.Clip = null;
                    sprite.Brush = null;
                    sprite.Dispose();
                    sprite = null;
                }
                if (clipGeo != null) { clipGeo.StopAnimation("Size"); clipGeo.Dispose(); clipGeo = null; }
                clip?.Dispose(); clip = null;
                if (brush != null) { brush.StopAnimation("EllipseCenter"); brush.Dispose(); brush = null; }
                sizeExpr?.Dispose(); sizeExpr = null;
                clipSizeExpr?.Dispose(); clipSizeExpr = null;
                centerExpr?.Dispose(); centerExpr = null;
            }
            catch { }
        }

        PointerEventHandler entered = (_, _) => { hovered = true; Update(true); };
        PointerEventHandler exited = (_, _) => { hovered = false; Update(false); };
        Action changed = () =>
        {
            if (!Active()) ReleaseResources();
            else if (hovered) Update(true);
        };

        pointerTarget.AddHandler(UIElement.PointerEnteredEvent, entered, true);
        pointerTarget.AddHandler(UIElement.PointerExitedEvent, exited, true);
        MotionUi.Changed += changed;

        MotionUi.TrackRelease(pointerTarget, () =>
        {
            pointerTarget.RemoveHandler(UIElement.PointerEnteredEvent, entered);
            pointerTarget.RemoveHandler(UIElement.PointerExitedEvent, exited);
            MotionUi.Changed -= changed;
            ReleaseResources();
        });
    }
}
