using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Openfy.Windows.Services;

namespace Openfy.Windows.Views;

public sealed class StartupWindow : Window
{
    private readonly Image logo = Ui.Image(80);
    private readonly TextBlock message = Ui.Muted(I18n.T("startup.opening"), 14);
    private readonly StackPanel actions = Ui.Row();
    private readonly Button retryButton, exitButton;
    private bool finishing, pulsing;
    public StartupWindow(Action retry, Action exit)
    {
        Title = "Openfy";
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "Openfy.ico"));
        AppWindow.TitleBar.BackgroundColor = AppWindow.TitleBar.ButtonBackgroundColor = Ui.Brush(Ui.P.Bg).Color;
        AppWindow.TitleBar.ForegroundColor = AppWindow.TitleBar.ButtonForegroundColor = Ui.Brush(Ui.P.TextMuted).Color;
        if (AppWindow.Presenter is Microsoft.UI.Windowing.OverlappedPresenter presenter) { presenter.IsResizable = false; presenter.IsMaximizable = false; presenter.IsMinimizable = false; }
        WindowsIntegration.ResizeDefault(this, 420, 300);
        var work = WindowsIntegration.Display(WindowsIntegration.Handle(this)).Work;
        AppWindow.Move(new(work.Left + (work.Width - AppWindow.Size.Width) / 2, work.Top + (work.Height - AppWindow.Size.Height) / 2));
        Ui.Cover(logo, Path.Combine(AppContext.BaseDirectory, "Assets", "Openfy.png"));
        message.TextAlignment = TextAlignment.Center; message.MaxWidth = 340;
        AutomationProperties.SetLiveSetting(message, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
        retryButton = Ui.PrimaryButton(I18n.T("common.retry"), retry);
        exitButton = Ui.Button(I18n.T("desktop.startup.exit"), exit);
        actions.Children.Add(retryButton); actions.Children.Add(exitButton);
        actions.HorizontalAlignment = HorizontalAlignment.Center; actions.Visibility = Visibility.Collapsed;
        var stack = new StackPanel { Spacing = 24, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        stack.Children.Add(logo); stack.Children.Add(message); stack.Children.Add(actions);
        Content = new Grid { Background = Ui.Brush(Ui.P.Bg), RequestedTheme = ThemeStartup.ElementTheme, Padding = new(24), Children = { stack } };
        AutomationProperties.SetAutomationId((FrameworkElement)Content, "startup-screen");
        AppWindow.Closing += (_, args) => { if (!finishing) { args.Cancel = true; exit(); } };
    }
    public void Loading(bool effects) { message.Text = I18n.T("startup.opening"); actions.Visibility = Visibility.Collapsed; SetMotion(effects); }
    public void SetMotion(bool effects)
    {
        StopPulse();
        if (!effects || !WindowsIntegration.AnimationsEnabled) return;
        var visual = ElementCompositionPreview.GetElementVisual(logo);
        var compositor = visual.Compositor;
        float side = (float)(logo.ActualWidth > 0 ? logo.ActualWidth : 80);
        visual.CenterPoint = new Vector3(side / 2f, side / 2f, 0f);
        var ease = compositor.CreateCubicBezierEasingFunction(new(0.45f, 0f), new(0.55f, 1f));
        var animation = compositor.CreateVector3KeyFrameAnimation();
        animation.InsertKeyFrame(0f, Vector3.One, ease);
        animation.InsertKeyFrame(0.5f, new Vector3(1.04f, 1.04f, 1f), ease);
        animation.InsertKeyFrame(1f, Vector3.One, ease);
        animation.Duration = TimeSpan.FromMilliseconds(1400);
        animation.IterationBehavior = AnimationIterationBehavior.Forever;
        visual.StartAnimation("Scale", animation);
        pulsing = true;
    }
    private void StopPulse()
    {
        if (!pulsing) return;
        pulsing = false;
        var visual = ElementCompositionPreview.GetElementVisual(logo);
        visual.StopAnimation("Scale");
        visual.Scale = Vector3.One;
    }
    public void Fail(Exception? error = null)
    {
        StopPulse();
        string retryLabel = I18n.T("common.retry");
        string exitLabel = I18n.T("desktop.startup.exit");
        retryButton.Content = retryLabel; AutomationProperties.SetName(retryButton, retryLabel);
        exitButton.Content = exitLabel; AutomationProperties.SetName(exitButton, exitLabel);
        message.Text = I18n.T(error is TimeoutException ? "desktop.startup.timeoutError" : "desktop.startup.launchError");
        actions.Visibility = Visibility.Visible;
        WindowsIntegration.ResizeDefault(this, 420, 360);
        actions.Children.OfType<Button>().First().Focus(FocusState.Programmatic);
    }
    public void Finish() { if (finishing) return; finishing = true; StopPulse(); Ui.ReleaseTree((FrameworkElement)Content); Close(); }
}
