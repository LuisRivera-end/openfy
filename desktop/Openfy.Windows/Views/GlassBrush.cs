using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using Microsoft.Graphics.Canvas.Effects;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Color = Windows.UI.Color;

namespace Openfy.Windows.Views;

internal sealed class GlassBrush(Compositor compositor, float blurAmount, float tintOpacity) : XamlCompositionBrushBase
{
    private const string Backdrop = "Backdrop";
    private const string TintProperty = "Tint.Color";
    // Compiling a Win2D GaussianBlur + Saturation + Composite effect factory allocates native D2D/DComp
    // shader state per call; cache factories per Compositor and blur radius across live theme swaps.
    private static readonly ConditionalWeakTable<Compositor, Dictionary<float, CompositionEffectFactory>> Factories = new();
    private CompositionBackdropBrush? backdrop;
    private Color tintColor;

    public Color TintColor
    {
        get => tintColor;
        set
        {
            if (tintColor == value) return;
            tintColor = value;
            CompositionBrush?.Properties.InsertColor(TintProperty, EffectTint);
        }
    }

    private Color EffectTint => Color.FromArgb((byte)MathF.Round(tintColor.A * tintOpacity),
        tintColor.R, tintColor.G, tintColor.B);

    private static CompositionEffectFactory GetFactory(Compositor compositor, float blurAmount)
    {
        var cache = Factories.GetOrCreateValue(compositor);
        if (cache.TryGetValue(blurAmount, out var existing)) return existing;
        using var blur = new GaussianBlurEffect
        {
            BlurAmount = blurAmount,
            BorderMode = EffectBorderMode.Hard,
            Source = new CompositionEffectSourceParameter(Backdrop)
        };
        using var saturation = new SaturationEffect { Saturation = 1.8f, Source = blur };
        using var tint = new ColorSourceEffect { Name = "Tint", Color = default };
        using var composite = new CompositeEffect { Sources = { saturation, tint } };
        var created = compositor.CreateEffectFactory(composite, [TintProperty]);
        cache[blurAmount] = created;
        return created;
    }

    protected override void OnConnected()
    {
        if (CompositionBrush != null) return;

        CompositionEffectBrush? effect = null;
        try
        {
            var factory = GetFactory(compositor, blurAmount);
            effect = factory.CreateBrush();
            effect.Properties.InsertColor(TintProperty, EffectTint);
            backdrop = compositor.CreateBackdropBrush();
            effect.SetSourceParameter(Backdrop, backdrop);
            CompositionBrush = effect;
        }
        catch (COMException error)
        {
            if (Factories.TryGetValue(compositor, out var cache) && cache.Remove(blurAmount, out var stale))
                stale.Dispose();
            effect?.Dispose();
            backdrop?.Dispose();
            backdrop = null;
            SessionLog.Write("playback.glass", "failed", error: error);
        }
    }

    internal void Dispose() => OnDisconnected();

    protected override void OnDisconnected()
    {
        var brush = CompositionBrush;
        CompositionBrush = null;
        brush?.Dispose();
        backdrop?.Dispose();
        backdrop = null;
    }
}
