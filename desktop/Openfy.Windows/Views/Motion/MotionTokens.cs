using System.Numerics;
using Microsoft.UI.Composition;

namespace Openfy.Windows.Views;

/// <summary>Shared DWM compositor spring and easing presets for Motion UI.</summary>
internal static class MotionTokens
{
    public static SpringScalarNaturalMotionAnimation SpringScalar(Compositor compositor, float damping, int periodMs, float finalValue)
    {
        var spring = compositor.CreateSpringScalarAnimation();
        spring.DampingRatio = damping;
        spring.Period = TimeSpan.FromMilliseconds(periodMs);
        spring.FinalValue = finalValue;
        return spring;
    }

    public static SpringVector2NaturalMotionAnimation SpringVector2(Compositor compositor, float damping, int periodMs, Vector2 finalValue)
    {
        var spring = compositor.CreateSpringVector2Animation();
        spring.DampingRatio = damping;
        spring.Period = TimeSpan.FromMilliseconds(periodMs);
        spring.FinalValue = finalValue;
        return spring;
    }

    public static SpringVector3NaturalMotionAnimation SpringVector3(Compositor compositor, float damping, int periodMs, Vector3 finalValue)
    {
        var spring = compositor.CreateSpringVector3Animation();
        spring.DampingRatio = damping;
        spring.Period = TimeSpan.FromMilliseconds(periodMs);
        spring.FinalValue = finalValue;
        return spring;
    }

    public static SpringScalarNaturalMotionAnimation SpringSnappyScalar(Compositor compositor, float finalValue) => SpringScalar(compositor, 0.80f, 42, finalValue);
    public static SpringVector3NaturalMotionAnimation SpringSnappyVector3(Compositor compositor, Vector3 finalValue) => SpringVector3(compositor, 0.80f, 42, finalValue);

    public static SpringVector3NaturalMotionAnimation SpringBouncyVector3(Compositor compositor, Vector3 finalValue) => SpringVector3(compositor, 0.52f, 48, finalValue);

    public static SpringScalarNaturalMotionAnimation SpringResponsiveScalar(Compositor compositor, float finalValue) => SpringScalar(compositor, 0.86f, 58, finalValue);
    public static SpringVector2NaturalMotionAnimation SpringResponsiveVector2(Compositor compositor, Vector2 finalValue) => SpringVector2(compositor, 0.86f, 58, finalValue);
    public static SpringVector3NaturalMotionAnimation SpringResponsiveVector3(Compositor compositor, Vector3 finalValue) => SpringVector3(compositor, 0.86f, 58, finalValue);

    public static SpringScalarNaturalMotionAnimation SpringGentleScalar(Compositor compositor, float finalValue) => SpringScalar(compositor, 0.92f, 76, finalValue);
    public static SpringVector3NaturalMotionAnimation SpringGentleVector3(Compositor compositor, Vector3 finalValue) => SpringVector3(compositor, 0.92f, 76, finalValue);

    public static CompositionEasingFunction EaseStandard(Compositor compositor) => compositor.CreateCubicBezierEasingFunction(new Vector2(0.16f, 1f), new Vector2(0.3f, 1f));
    public static CompositionEasingFunction EaseExit(Compositor compositor) => compositor.CreateCubicBezierEasingFunction(new Vector2(0.4f, 0f), new Vector2(1f, 1f));
}
