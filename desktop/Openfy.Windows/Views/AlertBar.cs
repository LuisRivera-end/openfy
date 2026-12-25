using System.ComponentModel;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Openfy.Core;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;

namespace Openfy.Windows.Views;

/// <summary>The model's alert in a native <see cref="InfoBar"/>, shared by the main, full-screen, mini and widget windows.</summary>
internal sealed partial class AlertBar : UserControl
{
    private readonly MainViewModel model;
    private readonly InfoBar bar = new() { IsOpen = false, IsClosable = true };
    private readonly Button retry;
    private readonly DispatcherTimer timer = new();
    private bool detached;
    public string Text => bar.IsOpen ? bar.Message : "";

    public AlertBar(MainViewModel model)
    {
        this.model = model;
        retry = Ui.Button(I18n.T("common.retry"), () => _ = model.RetryErrorAsync());
        retry.MinHeight = 40; retry.Margin = new(0, -4, 0, -4);
        AutomationProperties.SetLiveSetting(bar, AutomationLiveSetting.Polite);
        Content = bar; Visibility = Visibility.Collapsed;
        timer.Tick += Expire; bar.CloseButtonClick += Close; model.PropertyChanged += Changed;
        // Reading it with the pointer or reaching it with the keyboard holds it.
        PointerEntered += (_, _) => timer.Stop(); PointerExited += (_, _) => Restart();
        GotFocus += (_, _) => timer.Stop(); LostFocus += (_, _) => Restart();
        Refresh();
    }

    public void Detach()
    {
        if (detached) return;
        detached = true; timer.Stop(); timer.Tick -= Expire; bar.CloseButtonClick -= Close; model.PropertyChanged -= Changed;
    }

    private void Changed(object? sender, PropertyChangedEventArgs args)
    {
        if (args.PropertyName == nameof(model.Error)) Refresh();
        else if (args.PropertyName == nameof(model.Buffering) && bar.IsOpen) RefreshAction();
    }

    private void Refresh()
    {
        timer.Stop();
        bool shown = model.Error.Length > 0;
        bool announce = shown && (!bar.IsOpen || bar.Message != model.Error);
        bar.Severity = model.ErrorSeverity switch
        {
            AlertSeverity.Error => InfoBarSeverity.Error, AlertSeverity.Warning => InfoBarSeverity.Warning,
            AlertSeverity.Success => InfoBarSeverity.Success, _ => InfoBarSeverity.Informational,
        };
        bar.Message = model.Error; AutomationProperties.SetName(bar, model.Error);
        RefreshAction();
        bar.IsOpen = shown; Visibility = shown ? Visibility.Visible : Visibility.Collapsed;
        if (announce) FrameworkElementAutomationPeer.CreatePeerForElement(bar)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
        Restart();
    }

    private void RefreshAction()
    {
        bool can = model.CanRetryError;
        if (can) { retry.Content = model.RetryLabel; AutomationProperties.SetName(retry, model.RetryLabel); }
        if (can != (bar.ActionButton != null)) bar.ActionButton = can ? retry : null;
    }

    private void Restart()
    {
        timer.Stop();
        if (detached || !bar.IsOpen || model.ErrorIsPlayback || Alerts.Duration(model.ErrorSeverity, model.CanRetryError) is not { } duration) return;
        timer.Interval = TimeSpan.FromMilliseconds(duration); timer.Start();
    }

    private void Expire(object? sender, object args) => model.DismissError();
    private void Close(InfoBar sender, object args) => model.DismissError();
}
