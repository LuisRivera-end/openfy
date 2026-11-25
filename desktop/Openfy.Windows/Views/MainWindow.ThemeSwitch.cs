using Microsoft.UI.Xaml;
using Openfy.Core;
using Openfy.Windows.Services;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    internal sealed record WindowSnapshot(WindowPlacement Placement, double PageOffset, bool Queue, bool Lyrics, NavigationHistory History, string Search);

    internal WindowSnapshot Snapshot() =>
        new(WindowsIntegration.Placement(this), pageScroll.VerticalOffset, queueVisible, lyricsVisible, history, search.Text);

    internal void Restore(WindowSnapshot state)
    {
        history = state.History;
        if (search.Text != state.Search)
        {
            restoringSearch = true;
            try { search.Text = state.Search; }
            finally { restoringSearch = false; }
        }
        queueVisible = state.Queue;
        lyricsVisible = state.Lyrics;
        BuildSide();
        PanelsChanged?.Invoke();
    }

    internal void RestoreScroll(WindowSnapshot state, bool personalization)
    {
        if (personalization && personalizationSection != null) personalizationSection.StartBringIntoView(new BringIntoViewOptions { AnimationDesired = WindowsIntegration.AnimationsEnabled });
        else pageScroll.ChangeView(null, state.PageOffset, null, true);
    }
}
