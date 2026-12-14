using Microsoft.UI.Xaml;
using Openfy.Core;
using Openfy.Windows.Services;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    internal sealed record WindowSnapshot(WindowPlacement Placement, double PageOffset, bool Queue, bool Lyrics, NavigationHistory History, string Search, string SettingsSection, string PersonalizationTab);

    internal WindowSnapshot Snapshot() =>
        new(WindowsIntegration.Placement(this), pageScroll.VerticalOffset, queueVisible, lyricsVisible, history, search.Text, model.SettingsSection, personalizationTab);

    internal void Restore(WindowSnapshot state)
    {
        history = state.History;
        if (search.Text != state.Search)
        {
            restoringSearch = true;
            try { search.Text = state.Search; }
            finally { restoringSearch = false; }
        }
        MotionUi.SetVisible(clearSearchButton, search.Text.Length > 0, durationMs: 0);
        queueVisible = state.Queue;
        lyricsVisible = state.Lyrics;
        personalizationTab = NormalizePersonalizationTab(state.PersonalizationTab);
        if (model.Page == "settings")
        {
            if (!string.Equals(model.SettingsSection, state.SettingsSection, StringComparison.Ordinal))
                model.ShowLocal("settings", state.SettingsSection);
            else if (personalizationTab != "theme")
            {
                BuildCatalog();
                Appearance.Apply(catalog);
            }
        }
        BuildSide();
        PanelsChanged?.Invoke();
    }

    internal void RestoreScroll(WindowSnapshot state, bool personalization)
    {
        if (personalization && model.Page == "settings" && model.SettingsSection == "personalization")
            pageScroll.ChangeView(null, state.PageOffset, null, true);
        else if (personalization && personalizationSection != null)
            personalizationSection.StartBringIntoView(new BringIntoViewOptions { AnimationDesired = WindowsIntegration.AnimationsEnabled });
        else
            pageScroll.ChangeView(null, state.PageOffset, null, true);
    }
}
