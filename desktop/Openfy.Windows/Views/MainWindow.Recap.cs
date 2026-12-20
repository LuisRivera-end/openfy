using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Openfy.Core;
using Openfy.Windows.Services;
using VirtualKey = global::Windows.System.VirtualKey;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private Grid? recapOverlay;
    private RecapWebViewHost? recapSession;
    private KeyEventHandler? recapKeyHandler;

    public async Task OpenRecapAsync(string periodId)
    {
        if (recapOverlay != null) return;
        var summary = await model.LoadRecapSummaryAsync(periodId);
        if (summary == null)
        {
            ShowNotice(I18n.T("recap.states.loadError"));
            return;
        }
        await OpenRecapOverlayAsync(summary, checkMode: false);
    }

    private async Task OpenRecapOverlayAsync(RecapSummary summary, bool checkMode)
    {
        if (recapOverlay != null || root.XamlRoot == null) return;
        await model.LoadRecapSeenAsync();
        await model.RecapAudio.InitializeAsync();

        var previousFocus = FocusManager.GetFocusedElement(root.XamlRoot) as Control;
        var session = new RecapWebViewHost(
            this,
            model,
            summary,
            checkMode,
            previousFocus,
            CloseRecapOverlay,
            ShowNotice);

        recapSession = session;
        recapOverlay = session.Root;

        recapKeyHandler = (_, args) =>
        {
            if (recapSession == null) return;
            switch (args.Key)
            {
                case VirtualKey.Escape:
                    args.Handled = true;
                    CloseRecapOverlay();
                    break;
                case VirtualKey.Left:
                    args.Handled = true;
                    recapSession.SendCommand(new RecapPrevCommand());
                    break;
                case VirtualKey.Right:
                    args.Handled = true;
                    recapSession.SendCommand(new RecapNextCommand());
                    break;
                case VirtualKey.Space:
                    args.Handled = true;
                    recapSession.SendCommand(new RecapTogglePauseCommand());
                    break;
                case VirtualKey.M:
                    args.Handled = true;
                    recapSession.SendCommand(new RecapToggleMuteCommand());
                    break;
            }
        };
        session.Root.PreviewKeyDown += recapKeyHandler;
        root.Children.Add(session.Root);

        bool started = await session.StartAsync();
        if (!started && ReferenceEquals(recapSession, session))
            CloseRecapOverlay();
    }

    private void CloseRecapOverlay()
    {
        var session = recapSession;
        var overlay = recapOverlay;
        var keyHandler = recapKeyHandler;
        recapSession = null;
        recapOverlay = null;
        recapKeyHandler = null;

        if (overlay != null && keyHandler != null)
            overlay.PreviewKeyDown -= keyHandler;

        if (session != null)
        {
            _ = model.MarkRecapSeenAsync(session.Summary.PeriodId);
            session.Dispose();
        }
        if (overlay != null)
        {
            Ui.ReleaseTree(overlay, permanent: true);
            root.Children.Remove(overlay);
        }
        session?.RestoreFocus();
    }
}
