using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;
using Rect = Windows.Foundation.Rect;

namespace Openfy.Windows.Views;

internal enum TactileKind
{
    Button,
    Primary,
    Card
}

/// <summary>
/// Centralized Composition Motion UI coordinator. All per-element state lives in <see cref="AttachmentProperty"/>
/// so CsWinRT wrapper recycling never drops cleanup, and all visuals stay strictly in Composition (never XAML *Transition).
/// </summary>
internal static class MotionUi
{
    public static readonly DependencyProperty AttachmentProperty = DependencyProperty.RegisterAttached(
        "MotionAttachment", typeof(object), typeof(MotionUi), new PropertyMetadata(null));

    private static MainViewModel? activeModel;
    private static bool subscribedSystem;

    public static bool BaseMotion => (activeModel?.Settings.Effects ?? true) && WindowsIntegration.AnimationsEnabled;
    public static bool RichMotion => BaseMotion && (activeModel?.Settings.MotionUi ?? true);
    public static bool IsLiquid => Themes.IsLiquid(activeModel?.Settings.Theme ?? ThemeStartup.Theme);

    public static event Action? Changed;

    public static void Attach(MainViewModel model)
    {
        if (!ReferenceEquals(activeModel, model))
        {
            if (activeModel != null) activeModel.SettingsChanged -= OnSettingsChanged;
            activeModel = model;
            activeModel.SettingsChanged += OnSettingsChanged;
        }
        if (!subscribedSystem)
        {
            subscribedSystem = true;
            WindowsIntegration.AnimationsEnabledChanged += OnAnimationsChanged;
        }
    }

    private static void OnSettingsChanged() => Changed?.Invoke();
    private static void OnAnimationsChanged() => Changed?.Invoke();

    internal sealed class MotionAttachment : IDisposable
    {
        public Visual? Visual;
        public bool TranslationEnabled;
        public ExpressionAnimation? CenterExpression;
        public TactileKind Tactile;
        public bool TactileAttached;
        public bool Hovered;
        public bool Pressed;
        public bool LyricActive;
        public bool LyricInitialized;
        public bool CenterIsLeft;
        public int VisibilityGeneration;
        public CompositionScopedBatch? VisibilityBatch;
        public global::Windows.Foundation.TypedEventHandler<object, CompositionBatchCompletedEventArgs>? VisibilityCompleted;
        public int EntranceGeneration;
        public CompositionScopedBatch? EntranceBatch;
        public global::Windows.Foundation.TypedEventHandler<object, CompositionBatchCompletedEventArgs>? EntranceCompleted;
        public int OpacityGeneration;
        public CompositionScopedBatch? OpacityBatch;
        public global::Windows.Foundation.TypedEventHandler<object, CompositionBatchCompletedEventArgs>? OpacityCompleted;
        public EqualizerState? Equalizer;
        public readonly List<Action> DetachCallbacks = [];
        public readonly List<IDisposable> Disposables = [];

        public void CancelVisibilityBatch()
        {
            if (VisibilityBatch == null) return;
            if (VisibilityCompleted != null) VisibilityBatch.Completed -= VisibilityCompleted;
            VisibilityCompleted = null;
            VisibilityBatch.Dispose();
            VisibilityBatch = null;
        }

        public void CancelEntranceBatch()
        {
            if (EntranceBatch == null) return;
            if (EntranceCompleted != null) EntranceBatch.Completed -= EntranceCompleted;
            EntranceCompleted = null;
            EntranceBatch.Dispose();
            EntranceBatch = null;
        }

        public void CancelOpacityBatch()
        {
            if (OpacityBatch == null) return;
            if (OpacityCompleted != null) OpacityBatch.Completed -= OpacityCompleted;
            OpacityCompleted = null;
            OpacityBatch.Dispose();
            OpacityBatch = null;
        }

        public void Dispose()
        {
            VisibilityGeneration++;
            EntranceGeneration++;
            OpacityGeneration++;
            CancelVisibilityBatch();
            CancelEntranceBatch();
            CancelOpacityBatch();

            foreach (var detach in DetachCallbacks)
            {
                try { detach(); } catch { }
            }
            DetachCallbacks.Clear();

            if (Visual != null)
            {
                try
                {
                    Visual.StopAnimation("CenterPoint");
                    Visual.StopAnimation("Scale");
                    Visual.StopAnimation("Opacity");
                    Visual.StopAnimation("RotationAngleInDegrees");
                    if (TranslationEnabled)
                    {
                        Visual.StopAnimation("Translation.X");
                        Visual.StopAnimation("Translation.Y");
                        Visual.Properties.InsertVector3("Translation", Vector3.Zero);
                    }
                    Visual.Scale = Vector3.One;
                    Visual.RotationAngleInDegrees = 0f;
                    Visual.Opacity = 1f;
                }
                catch { }
                Visual = null;
            }

            CenterExpression?.Dispose();
            CenterExpression = null;

            foreach (var disposable in Disposables)
            {
                try { disposable.Dispose(); } catch { }
            }
            Disposables.Clear();

            Equalizer?.Dispose();
            Equalizer = null;
        }
    }

    internal sealed class EqualizerState : IDisposable
    {
        public readonly FrameworkElement Host;
        public ContainerVisual? Root;
        public CompositionColorBrush? Brush;
        public SpriteVisual[]? Bars;
        public bool IsPlaying;

        public EqualizerState(FrameworkElement host) => Host = host;

        public void Update(bool active, bool playing, global::Windows.UI.Color color)
        {
            if (!active)
            {
                Dispose();
                return;
            }
            if (Root == null)
            {
                var hostVisual = ElementCompositionPreview.GetElementVisual(Host);
                var compositor = hostVisual.Compositor;
                Brush = compositor.CreateColorBrush(color);
                Root = compositor.CreateContainerVisual();
                Root.Size = new Vector2(14f, 14f);
                Bars = new SpriteVisual[3];
                float[] xs = [1f, 5.5f, 10f];
                for (int i = 0; i < 3; i++)
                {
                    var bar = compositor.CreateSpriteVisual();
                    bar.Brush = Brush;
                    bar.Size = new Vector2(2.5f, 12f);
                    bar.Offset = new Vector3(xs[i], 1f, 0f);
                    bar.CenterPoint = new Vector3(1.25f, 12f, 0f);
                    Root.Children.InsertAtTop(bar);
                    Bars[i] = bar;
                }
                ElementCompositionPreview.SetElementChildVisual(Host, Root);
                IsPlaying = !playing;
            }
            else if (Brush != null)
            {
                Brush.Color = color;
            }

            if (Bars == null || IsPlaying == playing) return;
            IsPlaying = playing;

            if (playing)
            {
                int[] durations = [520, 430, 610];
                float[][] keys =
                [
                    [0.35f, 0.95f, 0.45f, 0.80f, 0.35f],
                    [0.85f, 0.30f, 1.00f, 0.42f, 0.85f],
                    [0.50f, 0.90f, 0.28f, 0.72f, 0.50f]
                ];
                var compositor = Root!.Compositor;
                using var ease = MotionTokens.EaseStandard(compositor);
                for (int i = 0; i < 3; i++)
                {
                    using var anim = compositor.CreateScalarKeyFrameAnimation();
                    var k = keys[i];
                    for (int s = 0; s < k.Length; s++) anim.InsertKeyFrame((float)s / (k.Length - 1), k[s], ease);
                    anim.Duration = TimeSpan.FromMilliseconds(durations[i]);
                    anim.IterationBehavior = AnimationIterationBehavior.Forever;
                    Bars[i].StartAnimation("Scale.Y", anim);
                }
            }
            else
            {
                float[] resting = [0.32f, 0.52f, 0.38f];
                for (int i = 0; i < 3; i++)
                {
                    Bars[i].StopAnimation("Scale.Y");
                    Bars[i].Scale = new Vector3(1f, resting[i], 1f);
                }
            }
        }

        public void Dispose()
        {
            if (Root == null) return;
            try
            {
                ElementCompositionPreview.SetElementChildVisual(Host, null);
                if (Bars != null)
                {
                    foreach (var bar in Bars)
                    {
                        bar.StopAnimation("Scale.Y");
                        bar.Brush = null;
                        bar.Dispose();
                    }
                    Bars = null;
                }
                Root.Children.RemoveAll();
                Root.Dispose();
                Root = null;
                Brush?.Dispose();
                Brush = null;
            }
            catch { }
        }
    }

    internal static MotionAttachment? GetAttachment(DependencyObject? element)
        => element is FrameworkElement fe ? fe.GetValue(AttachmentProperty) as MotionAttachment : null;

    internal static MotionAttachment GetOrCreate(FrameworkElement element)
    {
        if (element.GetValue(AttachmentProperty) is MotionAttachment existing) return existing;
        var created = new MotionAttachment();
        element.SetValue(AttachmentProperty, created);
        return created;
    }

    public static void TrackRelease(FrameworkElement element, Action detach)
        => GetOrCreate(element).DetachCallbacks.Add(detach);

    public static void TrackDisposable(FrameworkElement element, IDisposable disposable)
        => GetOrCreate(element).Disposables.Add(disposable);

    public static void Release(DependencyObject? element)
    {
        if (element is not FrameworkElement fe) return;
        if (fe.GetValue(AttachmentProperty) is not MotionAttachment att) return;
        fe.ClearValue(AttachmentProperty);
        att.Dispose();
    }

    internal static Visual EnsureVisual(FrameworkElement element, MotionAttachment att, bool translation = false, bool center = false)
    {
        if (translation && !att.TranslationEnabled)
        {
            ElementCompositionPreview.SetIsTranslationEnabled(element, true);
            att.TranslationEnabled = true;
        }
        var visual = att.Visual ??= ElementCompositionPreview.GetElementVisual(element);
        if (center && (att.CenterExpression == null || att.CenterIsLeft))
        {
            att.CenterExpression?.Dispose();
            var expr = visual.Compositor.CreateExpressionAnimation("Vector3(this.Target.Size.X * 0.5f, this.Target.Size.Y * 0.5f, 0f)");
            att.CenterExpression = expr;
            att.CenterIsLeft = false;
            visual.StartAnimation("CenterPoint", expr);
        }
        return visual;
    }

    public static void AttachTactile(FrameworkElement element, TactileKind kind)
    {
        var att = GetOrCreate(element);
        att.Tactile = kind;
        if (att.TactileAttached) return;
        att.TactileAttached = true;

        PointerEventHandler entered = (_, _) => { att.Hovered = true; ApplyTactile(element, att); };
        PointerEventHandler exited = (_, _) => { att.Hovered = false; att.Pressed = false; ApplyTactile(element, att); };
        PointerEventHandler pressed = (_, args) =>
        {
            if (args.Pointer.PointerDeviceType == Microsoft.UI.Input.PointerDeviceType.Mouse && !args.GetCurrentPoint(element).Properties.IsLeftButtonPressed) return;
            att.Pressed = true;
            ApplyTactile(element, att);
        };
        PointerEventHandler released = (_, _) => { att.Pressed = false; ApplyTactile(element, att); };
        PointerEventHandler lost = (_, _) => { att.Pressed = false; ApplyTactile(element, att); };
        PointerEventHandler canceled = (_, _) => { att.Pressed = false; ApplyTactile(element, att); };

        element.AddHandler(UIElement.PointerEnteredEvent, entered, true);
        element.AddHandler(UIElement.PointerExitedEvent, exited, true);
        element.AddHandler(UIElement.PointerPressedEvent, pressed, true);
        element.AddHandler(UIElement.PointerReleasedEvent, released, true);
        element.AddHandler(UIElement.PointerCaptureLostEvent, lost, true);
        element.AddHandler(UIElement.PointerCanceledEvent, canceled, true);

        att.DetachCallbacks.Add(() =>
        {
            element.RemoveHandler(UIElement.PointerEnteredEvent, entered);
            element.RemoveHandler(UIElement.PointerExitedEvent, exited);
            element.RemoveHandler(UIElement.PointerPressedEvent, pressed);
            element.RemoveHandler(UIElement.PointerReleasedEvent, released);
            element.RemoveHandler(UIElement.PointerCaptureLostEvent, lost);
            element.RemoveHandler(UIElement.PointerCanceledEvent, canceled);
        });
    }

    private static (MotionAttachment Att, Visual Visual)? EnsureShadowVisual(
        FrameworkElement element, bool translation = false, bool center = false)
    {
        if (ClayVisuals.TryGetShadowHost(element) is not FrameworkElement host) return null;
        var att = GetOrCreate(host);
        return (att, EnsureVisual(host, att, translation, center));
    }

    private static void ApplyTactile(FrameworkElement element, MotionAttachment att)
    {
        // PressedBinding owns Clay tactile press depth and avoids scaling the inner button independently of its sibling shadow host.
        if (!RichMotion || Ui.IsClay && element is ButtonBase button && ClayVisuals.HandlesPress(button))
        {
            if (att.Visual != null)
            {
                att.Visual.StopAnimation("Scale");
                att.Visual.Scale = Vector3.One;
                if (att.TranslationEnabled)
                {
                    att.Visual.StopAnimation("Translation.Y");
                    att.Visual.Properties.InsertVector3("Translation", Vector3.Zero);
                }
            }
            return;
        }

        if (att.LyricActive) return;
        if (!att.Hovered && !att.Pressed && att.Visual == null) return;

        float scale = att.Tactile switch
        {
            TactileKind.Primary => att.Pressed ? 0.94f : att.Hovered ? 1.045f : 1.0f,
            TactileKind.Card => att.Pressed ? 0.985f : att.Hovered ? 1.015f : 1.0f,
            _ => att.Pressed ? 0.95f : 1.0f
        };
        float translateY = att.Tactile == TactileKind.Card
            ? (att.Pressed ? -1f : att.Hovered ? -3f : 0f)
            : 0f;

        var visual = EnsureVisual(element, att, translation: att.Tactile == TactileKind.Card, center: true);
        var compositor = visual.Compositor;

        using var scaleSpring = MotionTokens.SpringSnappyVector3(compositor, new Vector3(scale, scale, 1f));
        visual.StartAnimation("Scale", scaleSpring);

        if (att.Tactile == TactileKind.Card)
        {
            using var moveSpring = MotionTokens.SpringSnappyScalar(compositor, translateY);
            visual.StartAnimation("Translation.Y", moveSpring);
        }
    }

    public static void Pulse(FrameworkElement element, float peakScale = 1.24f, float damping = 0.52f, int periodMs = 48)
    {
        if (!RichMotion) return;
        var att = GetOrCreate(element);
        var visual = EnsureVisual(element, att, center: true);
        visual.StopAnimation("Scale");
        visual.Scale = new Vector3(peakScale, peakScale, 1f);
        using var spring = MotionTokens.SpringVector3(visual.Compositor, damping, periodMs, Vector3.One);
        visual.StartAnimation("Scale", spring);
    }

    public static void MorphSwap(FrameworkElement element)
    {
        if (!RichMotion) return;
        var att = GetOrCreate(element);
        var visual = EnsureVisual(element, att, center: true);
        var compositor = visual.Compositor;
        using var ease = MotionTokens.EaseStandard(compositor);

        using var scale = compositor.CreateVector3KeyFrameAnimation();
        scale.InsertKeyFrame(0f, new Vector3(0.76f, 0.76f, 1f));
        scale.InsertKeyFrame(1f, Vector3.One, ease);
        scale.Duration = TimeSpan.FromMilliseconds(150);

        using var rotate = compositor.CreateScalarKeyFrameAnimation();
        rotate.InsertKeyFrame(0f, -18f);
        rotate.InsertKeyFrame(1f, 0f, ease);
        rotate.Duration = TimeSpan.FromMilliseconds(150);

        visual.StartAnimation("Scale", scale);
        visual.StartAnimation("RotationAngleInDegrees", rotate);
    }

    public static void SlideSwap(FrameworkElement element, float offsetX)
    {
        if (!RichMotion) return;
        var att = GetOrCreate(element);
        var visual = EnsureVisual(element, att, translation: true);
        var compositor = visual.Compositor;
        using var ease = MotionTokens.EaseStandard(compositor);

        visual.StopAnimation("Translation.X");
        visual.StopAnimation("Opacity");
        visual.Properties.InsertVector3("Translation", new Vector3(offsetX, 0f, 0f));
        visual.Opacity = 0.35f;

        using var slide = compositor.CreateScalarKeyFrameAnimation();
        slide.InsertKeyFrame(1f, 0f, ease);
        slide.Duration = TimeSpan.FromMilliseconds(180);

        using var fade = compositor.CreateScalarKeyFrameAnimation();
        fade.InsertKeyFrame(1f, 1f, ease);
        fade.Duration = TimeSpan.FromMilliseconds(160);

        visual.StartAnimation("Translation.X", slide);
        visual.StartAnimation("Opacity", fade);
    }

    public static void SetOpacity(FrameworkElement element, float opacity, int durationMs = 160, bool requireRich = false)
    {
        var att = GetOrCreate(element);
        int gen = ++att.OpacityGeneration;
        att.CancelOpacityBatch();
        bool hadVisual = att.Visual != null;
        var visual = EnsureVisual(element, att);
        if (!hadVisual && Math.Abs(element.Opacity - 1.0) > 0.001)
        {
            visual.Opacity = (float)element.Opacity;
            element.Opacity = 1;
        }
        else if (element.Opacity != 1)
        {
            element.Opacity = 1;
        }
        bool animate = durationMs > 0 && (requireRich ? RichMotion : BaseMotion);
        if (!animate)
        {
            visual.StopAnimation("Opacity");
            visual.Opacity = opacity;
            if (ClayVisuals.TryGetShadowHost(element) is FrameworkElement shadowHost)
            {
                if (GetAttachment(shadowHost)?.Visual is { } sv)
                {
                    sv.StopAnimation("Opacity");
                    sv.Opacity = opacity;
                }
                else
                {
                    shadowHost.Opacity = opacity;
                }
            }
            return;
        }

        var shadow = EnsureShadowVisual(element);
        if (Math.Abs(visual.Opacity - opacity) < 0.005f && att.OpacityBatch == null)
        {
            visual.Opacity = opacity;
            if (shadow is { } s)
            {
                s.Visual.StopAnimation("Opacity");
                s.Visual.Opacity = opacity;
            }
            return;
        }

        var compositor = visual.Compositor;
        using var ease = opacity >= visual.Opacity ? MotionTokens.EaseStandard(compositor) : MotionTokens.EaseExit(compositor);
        using var anim = compositor.CreateScalarKeyFrameAnimation();
        anim.InsertKeyFrame(1f, opacity, ease);
        anim.Duration = TimeSpan.FromMilliseconds(durationMs);

        var batch = att.OpacityBatch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
        att.OpacityCompleted = (_, _) =>
        {
            att.CancelOpacityBatch();
            if (gen != att.OpacityGeneration || att.Visual == null) return;
            att.Visual.StopAnimation("Opacity");
            att.Visual.Opacity = opacity;
            if (shadow is { } s)
            {
                s.Visual.StopAnimation("Opacity");
                s.Visual.Opacity = opacity;
            }
        };
        batch.Completed += att.OpacityCompleted;
        visual.StartAnimation("Opacity", anim);
        shadow?.Visual.StartAnimation("Opacity", anim);
        batch.End();
    }

    public static void SetScale(FrameworkElement element, float scale, int durationMs = 140, bool requireRich = true)
    {
        var att = GetOrCreate(element);
        bool animate = durationMs > 0 && (requireRich ? RichMotion : BaseMotion);
        var target = new Vector3(scale, scale, 1f);
        if (!animate)
        {
            if (att.Visual != null)
            {
                att.Visual.StopAnimation("Scale");
                att.Visual.Scale = target;
            }
            return;
        }

        var visual = EnsureVisual(element, att, center: true);
        if (Math.Abs(visual.Scale.X - scale) < 0.005f && Math.Abs(visual.Scale.Y - scale) < 0.005f)
        {
            visual.Scale = target;
            return;
        }

        var compositor = visual.Compositor;
        using var ease = scale >= visual.Scale.X ? MotionTokens.EaseStandard(compositor) : MotionTokens.EaseExit(compositor);
        using var anim = compositor.CreateVector3KeyFrameAnimation();
        anim.InsertKeyFrame(1f, target, ease);
        anim.Duration = TimeSpan.FromMilliseconds(durationMs);
        visual.StartAnimation("Scale", anim);
    }

    public static void SetVisible(FrameworkElement element, bool visible, int durationMs = 180, float slideY = 0f, float scaleFrom = 1f, bool requireRich = true)
    {
        var att = GetOrCreate(element);
        bool animate = durationMs > 0 && (requireRich ? RichMotion : BaseMotion);
        int gen = ++att.VisibilityGeneration;
        att.CancelVisibilityBatch();

        static void ResetVisual(MotionAttachment targetAtt, bool translation, bool scale)
        {
            if (targetAtt.Visual == null) return;
            targetAtt.Visual.StopAnimation("Opacity");
            targetAtt.Visual.Opacity = 1f;
            if (translation || targetAtt.TranslationEnabled)
            {
                targetAtt.Visual.StopAnimation("Translation.Y");
                targetAtt.Visual.Properties.InsertVector3("Translation", Vector3.Zero);
            }
            if (scale)
            {
                targetAtt.Visual.StopAnimation("Scale");
                targetAtt.Visual.Scale = Vector3.One;
            }
        }

        if (!animate)
        {
            ResetVisual(att, att.TranslationEnabled, scale: true);
            if (ClayVisuals.TryGetShadowHost(element) is FrameworkElement shadowHost && GetAttachment(shadowHost) is { } shadowAtt)
                ResetVisual(shadowAtt, shadowAtt.TranslationEnabled, scale: true);
            element.IsHitTestVisible = visible;
            element.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
            return;
        }

        bool useTranslation = Math.Abs(slideY) > 0.01f;
        bool useScale = Math.Abs(scaleFrom - 1f) > 0.005f;
        var visual = EnsureVisual(element, att, translation: useTranslation, center: useScale);
        var shadow = EnsureShadowVisual(element, translation: useTranslation, center: useScale);
        var compositor = visual.Compositor;

        void PrimeHidden(Visual targetVisual)
        {
            targetVisual.StopAnimation("Opacity");
            targetVisual.Opacity = 0f;
            if (useTranslation)
            {
                targetVisual.StopAnimation("Translation.Y");
                targetVisual.Properties.InsertVector3("Translation", new Vector3(0f, slideY, 0f));
            }
            if (useScale)
            {
                targetVisual.StopAnimation("Scale");
                targetVisual.Scale = new Vector3(scaleFrom, scaleFrom, 1f);
            }
        }

        if (visible)
        {
            bool fromCollapsed = element.Visibility == Visibility.Collapsed;
            if (fromCollapsed)
            {
                PrimeHidden(visual);
                if (shadow is { } s) PrimeHidden(s.Visual);
            }
            element.Visibility = Visibility.Visible;
            element.IsHitTestVisible = true;

            using var ease = MotionTokens.EaseStandard(compositor);
            using var fade = compositor.CreateScalarKeyFrameAnimation();
            fade.InsertKeyFrame(1f, 1f, ease);
            fade.Duration = TimeSpan.FromMilliseconds(durationMs);

            var batch = att.VisibilityBatch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
            att.VisibilityCompleted = (_, _) =>
            {
                att.CancelVisibilityBatch();
                if (gen != att.VisibilityGeneration || att.Visual == null) return;
                ResetVisual(att, useTranslation, useScale);
                if (shadow is { } s) ResetVisual(s.Att, useTranslation, useScale);
            };
            batch.Completed += att.VisibilityCompleted;
            visual.StartAnimation("Opacity", fade);
            shadow?.Visual.StartAnimation("Opacity", fade);

            if (useTranslation)
            {
                using var slide = compositor.CreateScalarKeyFrameAnimation();
                slide.InsertKeyFrame(1f, 0f, ease);
                slide.Duration = TimeSpan.FromMilliseconds(durationMs);
                visual.StartAnimation("Translation.Y", slide);
                shadow?.Visual.StartAnimation("Translation.Y", slide);
            }
            if (useScale)
            {
                using var scale = compositor.CreateVector3KeyFrameAnimation();
                scale.InsertKeyFrame(1f, Vector3.One, ease);
                scale.Duration = TimeSpan.FromMilliseconds(durationMs);
                visual.StartAnimation("Scale", scale);
                shadow?.Visual.StartAnimation("Scale", scale);
            }
            batch.End();
        }
        else
        {
            if (element.Visibility == Visibility.Collapsed) return;
            element.IsHitTestVisible = false;

            using var ease = MotionTokens.EaseExit(compositor);
            using var fade = compositor.CreateScalarKeyFrameAnimation();
            fade.InsertKeyFrame(1f, 0f, ease);
            fade.Duration = TimeSpan.FromMilliseconds(durationMs);

            var batch = att.VisibilityBatch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
            att.VisibilityCompleted = (_, _) =>
            {
                att.CancelVisibilityBatch();
                if (gen != att.VisibilityGeneration || att.Visual == null) return;
                element.Visibility = Visibility.Collapsed;
                element.IsHitTestVisible = true;
                ResetVisual(att, useTranslation, useScale);
                if (shadow is { } s) ResetVisual(s.Att, useTranslation, useScale);
            };
            batch.Completed += att.VisibilityCompleted;
            visual.StartAnimation("Opacity", fade);
            shadow?.Visual.StartAnimation("Opacity", fade);

            if (useTranslation)
            {
                using var slide = compositor.CreateScalarKeyFrameAnimation();
                slide.InsertKeyFrame(1f, slideY, ease);
                slide.Duration = TimeSpan.FromMilliseconds(durationMs);
                visual.StartAnimation("Translation.Y", slide);
                shadow?.Visual.StartAnimation("Translation.Y", slide);
            }
            if (useScale)
            {
                using var scale = compositor.CreateVector3KeyFrameAnimation();
                scale.InsertKeyFrame(1f, new Vector3(scaleFrom, scaleFrom, 1f), ease);
                scale.Duration = TimeSpan.FromMilliseconds(durationMs);
                visual.StartAnimation("Scale", scale);
                shadow?.Visual.StartAnimation("Scale", scale);
            }
            batch.End();
        }
    }

    public static void AnimatePageEntrance(FrameworkElement element, float horizontalNudge = 0f)
    {
        var att = GetOrCreate(element);
        int gen = ++att.EntranceGeneration;
        att.CancelEntranceBatch();

        static void ResetEntrance(MotionAttachment targetAtt)
        {
            if (targetAtt.Visual == null) return;
            targetAtt.Visual.StopAnimation("Opacity");
            targetAtt.Visual.Opacity = 1f;
            if (targetAtt.TranslationEnabled)
            {
                targetAtt.Visual.StopAnimation("Translation.X");
                targetAtt.Visual.StopAnimation("Translation.Y");
                targetAtt.Visual.Properties.InsertVector3("Translation", Vector3.Zero);
            }
        }

        if (!RichMotion)
        {
            ResetEntrance(att);
            if (ClayVisuals.TryGetShadowHost(element) is FrameworkElement shadowHost && GetAttachment(shadowHost) is { } shadowAtt)
                ResetEntrance(shadowAtt);
            return;
        }

        var visual = EnsureVisual(element, att, translation: true);
        var shadow = EnsureShadowVisual(element, translation: true);
        var compositor = visual.Compositor;
        using var ease = MotionTokens.EaseStandard(compositor);

        void PrimeEntrance(Visual targetVisual)
        {
            targetVisual.StopAnimation("Opacity");
            targetVisual.StopAnimation("Translation.X");
            targetVisual.StopAnimation("Translation.Y");
            targetVisual.Properties.InsertVector3("Translation", new Vector3(horizontalNudge, 12f, 0f));
            targetVisual.Opacity = 0f;
        }
        PrimeEntrance(visual);
        if (shadow is { } s) PrimeEntrance(s.Visual);

        using var fade = compositor.CreateScalarKeyFrameAnimation();
        fade.InsertKeyFrame(1f, 1f, ease);
        fade.Duration = TimeSpan.FromMilliseconds(200);

        using var slideY = compositor.CreateScalarKeyFrameAnimation();
        slideY.InsertKeyFrame(1f, 0f, ease);
        slideY.Duration = TimeSpan.FromMilliseconds(200);

        var batch = att.EntranceBatch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
        att.EntranceCompleted = (_, _) =>
        {
            att.CancelEntranceBatch();
            if (gen != att.EntranceGeneration || att.Visual == null) return;
            ResetEntrance(att);
            if (shadow is { } completedShadow) ResetEntrance(completedShadow.Att);
        };
        batch.Completed += att.EntranceCompleted;
        visual.StartAnimation("Opacity", fade);
        visual.StartAnimation("Translation.Y", slideY);
        if (shadow is { } startedShadow)
        {
            startedShadow.Visual.StartAnimation("Opacity", fade);
            startedShadow.Visual.StartAnimation("Translation.Y", slideY);
        }

        if (Math.Abs(horizontalNudge) > 0.5f)
        {
            using var slideX = compositor.CreateScalarKeyFrameAnimation();
            slideX.InsertKeyFrame(1f, 0f, ease);
            slideX.Duration = TimeSpan.FromMilliseconds(220);
            visual.StartAnimation("Translation.X", slideX);
            shadow?.Visual.StartAnimation("Translation.X", slideX);
        }

        batch.End();
    }

    public static void StaggerChildren(Panel panel, int maxItems = 8, int stepMs = 22, float offsetY = 12f)
    {
        if (!RichMotion) return;
        int count = Math.Min(maxItems, panel.Children.Count);
        for (int i = 0; i < count; i++)
        {
            if (panel.Children[i] is not FrameworkElement child) continue;
            var att = GetOrCreate(child);
            var visual = EnsureVisual(child, att, translation: true);
            var compositor = visual.Compositor;
            using var ease = MotionTokens.EaseStandard(compositor);

            int delayMs = i * stepMs;
            visual.StopAnimation("Opacity");
            visual.StopAnimation("Translation.Y");
            visual.Opacity = 0f;
            visual.Properties.InsertVector3("Translation", new Vector3(0f, offsetY, 0f));

            using var fade = compositor.CreateScalarKeyFrameAnimation();
            fade.InsertKeyFrame(0f, 0f);
            fade.InsertKeyFrame(1f, 1f, ease);
            fade.Duration = TimeSpan.FromMilliseconds(180);
            fade.DelayTime = TimeSpan.FromMilliseconds(delayMs);
            fade.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;

            using var slide = compositor.CreateScalarKeyFrameAnimation();
            slide.InsertKeyFrame(0f, offsetY);
            slide.InsertKeyFrame(1f, 0f, ease);
            slide.Duration = TimeSpan.FromMilliseconds(220);
            slide.DelayTime = TimeSpan.FromMilliseconds(delayMs);
            slide.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;

            visual.StartAnimation("Opacity", fade);
            visual.StartAnimation("Translation.Y", slide);
        }
    }

    // Shared-element artwork flight state (scoped to the active window navigation).
    private sealed class FlightSnapshot
    {
        public required Rect SourceRect;
        public required ImageSource? Source;
        public required CornerRadius CornerRadius;
        public required long Timestamp;
    }

    private static FlightSnapshot? pendingFlight;
    private static int flightGeneration;
    private static CompositionScopedBatch? activeFlightBatch;
    private static global::Windows.Foundation.TypedEventHandler<object, CompositionBatchCompletedEventArgs>? activeFlightCompleted;
    private static Border? activeFlightGhost;
    private static Image? activeFlightImage;
    private static FrameworkElement? activeFlightDest;

    public static void CaptureFlight(FrameworkElement root, FrameworkElement? sourceArtwork, CornerRadius cornerRadius)
    {
        pendingFlight = null;
        if (!RichMotion || sourceArtwork == null || root.XamlRoot == null || !sourceArtwork.IsLoaded) return;
        double w = sourceArtwork.ActualWidth, h = sourceArtwork.ActualHeight;
        if (w < 16 || h < 16) return;
        var image = FindFirstImage(sourceArtwork);
        if (image?.Source == null) return;
        try
        {
            var rect = sourceArtwork.TransformToVisual(root).TransformBounds(new Rect(0, 0, w, h));
            if (rect.Width < 16 || rect.Height < 16) return;
            pendingFlight = new FlightSnapshot
            {
                SourceRect = rect,
                Source = image.Source,
                CornerRadius = cornerRadius,
                Timestamp = Environment.TickCount64
            };
        }
        catch { pendingFlight = null; }
    }

    public static void ClearPendingFlight() => pendingFlight = null;

    public static void CancelActiveFlight(Panel? overlayHost = null)
    {
        flightGeneration++;
        if (activeFlightBatch != null)
        {
            if (activeFlightCompleted != null) activeFlightBatch.Completed -= activeFlightCompleted;
            activeFlightCompleted = null;
            activeFlightBatch.Dispose();
            activeFlightBatch = null;
        }
        if (activeFlightDest != null && GetAttachment(activeFlightDest)?.Visual is { } destVisual)
        {
            try { destVisual.Opacity = 1f; } catch { }
        }
        activeFlightDest = null;
        if (activeFlightImage != null) { activeFlightImage.Source = null; activeFlightImage = null; }
        if (activeFlightGhost != null)
        {
            overlayHost?.Children.Remove(activeFlightGhost);
            (activeFlightGhost.Parent as Panel)?.Children.Remove(activeFlightGhost);
            activeFlightGhost.Child = null;
            activeFlightGhost = null;
        }
    }

    public static void TryPlayFlight(FrameworkElement root, Panel overlayHost, FrameworkElement destArtwork, CornerRadius destCornerRadius)
    {
        var snapshot = pendingFlight;
        pendingFlight = null;
        if (!RichMotion || snapshot == null || snapshot.Source == null) return;
        if (Environment.TickCount64 - snapshot.Timestamp > 900) return;

        RoutedEventHandler? onLoaded = null;
        onLoaded = (_, _) =>
        {
            destArtwork.Loaded -= onLoaded;
            if (!RichMotion || root.XamlRoot == null || !destArtwork.IsLoaded) return;
            double dw = destArtwork.ActualWidth, dh = destArtwork.ActualHeight;
            if (dw < 16 || dh < 16) return;

            Rect destRect;
            try { destRect = destArtwork.TransformToVisual(root).TransformBounds(new Rect(0, 0, dw, dh)); }
            catch { return; }
            if (destRect.Width < 16 || destRect.Height < 16) return;

            CancelActiveFlight(overlayHost);
            int own = ++flightGeneration;

            var destAtt = GetOrCreate(destArtwork);
            var destVisual = EnsureVisual(destArtwork, destAtt);
            destVisual.Opacity = 0f;
            activeFlightDest = destArtwork;

            var img = new Image { Source = snapshot.Source, Stretch = Stretch.UniformToFill };
            var ghost = new Border
            {
                Width = destRect.Width,
                Height = destRect.Height,
                CornerRadius = destCornerRadius,
                HorizontalAlignment = HorizontalAlignment.Left,
                VerticalAlignment = VerticalAlignment.Top,
                IsHitTestVisible = false,
                Child = img
            };
            activeFlightGhost = ghost;
            activeFlightImage = img;
            overlayHost.Children.Add(ghost);

            ElementCompositionPreview.SetIsTranslationEnabled(ghost, true);
            var ghostVisual = ElementCompositionPreview.GetElementVisual(ghost);
            var compositor = ghostVisual.Compositor;

            float sx = (float)(snapshot.SourceRect.Width / destRect.Width);
            float sy = (float)(snapshot.SourceRect.Height / destRect.Height);
            ghostVisual.Scale = new Vector3(sx, sy, 1f);
            ghostVisual.Properties.InsertVector3("Translation", new Vector3((float)snapshot.SourceRect.X, (float)snapshot.SourceRect.Y, 0f));

            using var ease = MotionTokens.EaseStandard(compositor);
            using var moveX = compositor.CreateScalarKeyFrameAnimation();
            moveX.InsertKeyFrame(1f, (float)destRect.X, ease);
            moveX.Duration = TimeSpan.FromMilliseconds(280);

            using var moveY = compositor.CreateScalarKeyFrameAnimation();
            moveY.InsertKeyFrame(1f, (float)destRect.Y, ease);
            moveY.Duration = TimeSpan.FromMilliseconds(280);

            using var scale = MotionTokens.SpringGentleVector3(compositor, Vector3.One);

            var batch = activeFlightBatch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
            activeFlightCompleted = (_, _) =>
            {
                if (own != flightGeneration) return;
                CancelActiveFlight(overlayHost);
            };
            batch.Completed += activeFlightCompleted;
            ghostVisual.StartAnimation("Translation.X", moveX);
            ghostVisual.StartAnimation("Translation.Y", moveY);
            ghostVisual.StartAnimation("Scale", scale);
            batch.End();
        };
        destArtwork.Loaded += onLoaded;
        TrackRelease(destArtwork, () => destArtwork.Loaded -= onLoaded);
    }

    public static void SetLyricEmphasis(FrameworkElement button, bool active, bool animate)
    {
        var att = GetAttachment(button);
        if (!RichMotion)
        {
            if (att != null)
            {
                att.LyricActive = false;
                att.LyricInitialized = false;
                if (att.Visual != null)
                {
                    att.Visual.StopAnimation("Scale");
                    att.Visual.Scale = Vector3.One;
                    if (att.TranslationEnabled)
                    {
                        att.Visual.StopAnimation("Translation.X");
                        att.Visual.Properties.InsertVector3("Translation", Vector3.Zero);
                    }
                }
            }
            return;
        }

        att ??= GetOrCreate(button);
        if (att.LyricInitialized && att.LyricActive == active) return;
        att.LyricInitialized = true;
        att.LyricActive = active;

        if (!active && att.Visual == null) return;

        var visual = EnsureVisual(button, att, translation: true, center: false);
        if (att.CenterExpression == null || !att.CenterIsLeft)
        {
            att.CenterExpression?.Dispose();
            var expr = visual.Compositor.CreateExpressionAnimation("Vector3(0f, this.Target.Size.Y * 0.5f, 0f)");
            att.CenterExpression = expr;
            att.CenterIsLeft = true;
            visual.StartAnimation("CenterPoint", expr);
        }

        var targetScale = active ? new Vector3(1.035f, 1.035f, 1f) : Vector3.One;
        float targetX = active ? 4f : 0f;

        if (!animate)
        {
            visual.StopAnimation("Scale");
            visual.StopAnimation("Translation.X");
            visual.Scale = targetScale;
            visual.Properties.InsertVector3("Translation", new Vector3(targetX, 0f, 0f));
            return;
        }

        var compositor = visual.Compositor;
        using var scaleSpring = MotionTokens.SpringGentleVector3(compositor, targetScale);
        using var xSpring = MotionTokens.SpringGentleScalar(compositor, targetX);
        visual.StartAnimation("Scale", scaleSpring);
        visual.StartAnimation("Translation.X", xSpring);
    }

    public static void SlideVerticalSwap(FrameworkElement element, float offsetY = 10f, int durationMs = 180)
    {
        if (!RichMotion) return;
        var att = GetOrCreate(element);
        var visual = EnsureVisual(element, att, translation: true);
        var compositor = visual.Compositor;
        using var ease = MotionTokens.EaseStandard(compositor);

        visual.StopAnimation("Translation.Y");
        visual.StopAnimation("Opacity");
        visual.Properties.InsertVector3("Translation", new Vector3(0f, offsetY, 0f));
        visual.Opacity = 0f;

        using var slide = compositor.CreateScalarKeyFrameAnimation();
        slide.InsertKeyFrame(1f, 0f, ease);
        slide.Duration = TimeSpan.FromMilliseconds(durationMs);

        using var fade = compositor.CreateScalarKeyFrameAnimation();
        fade.InsertKeyFrame(1f, 1f, ease);
        fade.Duration = TimeSpan.FromMilliseconds(durationMs);

        visual.StartAnimation("Translation.Y", slide);
        visual.StartAnimation("Opacity", fade);
    }

    public static void UpdateEqualizer(FrameworkElement eqHost, bool active, bool playing, global::Windows.UI.Color color)
    {
        if (!active)
        {
            if (GetAttachment(eqHost)?.Equalizer is { } existing)
            {
                existing.Dispose();
                GetAttachment(eqHost)!.Equalizer = null;
            }
            return;
        }
        var att = GetOrCreate(eqHost);
        att.Equalizer ??= new EqualizerState(eqHost);
        att.Equalizer.Update(true, playing, color);
    }

    private static Image? FindFirstImage(DependencyObject parent)
    {
        if (parent is Image img) return img;
        int count = VisualTreeHelper.GetChildrenCount(parent);
        for (int i = 0; i < count; i++)
        {
            if (FindFirstImage(VisualTreeHelper.GetChild(parent, i)) is { } found) return found;
        }
        return null;
    }
}
