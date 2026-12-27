using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Services;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private bool restoringStartupPlacement;
    public bool StartupRevealed { get; private set; }
    /// <summary>
    /// Completes the first time the window is visible with its content loaded. WinUI can raise
    /// Loaded while the window is still hidden, so visibility is checked as well.
    /// </summary>
    public async Task FirstShownAsync(CancellationToken cancellation)
    {
        if (!AppWindow.IsVisible) {
            var visible = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            global::Windows.Foundation.TypedEventHandler<Microsoft.UI.Windowing.AppWindow, Microsoft.UI.Windowing.AppWindowChangedEventArgs> changed = (sender, args) => { if (args.DidVisibilityChange && sender.IsVisible) visible.TrySetResult(); };
            AppWindow.Changed += changed;
            try { if (!AppWindow.IsVisible) await visible.Task.WaitAsync(cancellation); }
            finally { AppWindow.Changed -= changed; }
        }
        if (root.IsLoaded) return;
        var loaded = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        RoutedEventHandler handler = (_, _) => loaded.TrySetResult();
        root.Loaded += handler;
        try { if (!root.IsLoaded) await loaded.Task.WaitAsync(cancellation); }
        finally { root.Loaded -= handler; }
    }
    public async Task RevealStartupAsync(WindowPlacement? placement, Action handoff, CancellationToken cancellation)
    {
        restoringStartupPlacement = true;
        try { WindowsIntegration.Restore(this, placement); }
        finally { restoringStartupPlacement = false; }
        root.Opacity = 0; root.IsHitTestVisible = false;
        var loaded = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        RoutedEventHandler? handler = null;
        handler = (_, _) => { root.Loaded -= handler; loaded.TrySetResult(); };
        root.Loaded += handler;
        try {
            AppWindow.Show(false);
            if (root.IsLoaded) loaded.TrySetResult();
            await loaded.Task.WaitAsync(TimeSpan.FromSeconds(5), cancellation);
            root.UpdateLayout();
            cancellation.ThrowIfCancellationRequested();
            Title = "Openfy"; Activate(); handoff();
            if (model.Settings.Effects && WindowsIntegration.AnimationsEnabled) {
                var finished = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                var visual = ElementCompositionPreview.GetElementVisual(root);
                var compositor = visual.Compositor;
                var batch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
                var fade = compositor.CreateScalarKeyFrameAnimation();
                fade.InsertKeyFrame(0f, 0f);
                fade.InsertKeyFrame(1f, 1f, compositor.CreateCubicBezierEasingFunction(new(0f, 0f), new(0.2f, 1f)));
                fade.Duration = TimeSpan.FromMilliseconds(240);
                global::Windows.Foundation.TypedEventHandler<object, CompositionBatchCompletedEventArgs>? completed = null;
                completed = (_, _) => { batch.Completed -= completed; finished.TrySetResult(); };
                batch.Completed += completed;
                visual.StartAnimation("Opacity", fade);
                batch.End();
                try { await finished.Task.WaitAsync(TimeSpan.FromSeconds(2), cancellation); }
                catch (TimeoutException) { SessionLog.Write("startup.window", "fade-timeout"); }
                finally {
                    batch.Completed -= completed;
                    batch.Dispose();
                    visual.StopAnimation("Opacity");
                }
            }
            root.Opacity = 1; root.IsHitTestVisible = true; StartupRevealed = true;
            model.Settings.Windows["main"] = WindowsIntegration.Placement(this);
        } finally { root.Loaded -= handler; }
    }
    internal async Task RevealSwapAsync(CancellationToken cancellation)
    {
        var loaded = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        RoutedEventHandler? handler = null;
        handler = (_, _) => { root.Loaded -= handler; loaded.TrySetResult(); };
        root.Loaded += handler;
        try {
            if (root.IsLoaded) loaded.TrySetResult();
            await loaded.Task.WaitAsync(TimeSpan.FromSeconds(5), cancellation);
            root.UpdateLayout();
            StartupRevealed = true;
        } finally { root.Loaded -= handler; }
    }
}
