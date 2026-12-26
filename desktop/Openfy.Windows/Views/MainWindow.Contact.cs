using System.Diagnostics;
using System.Globalization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Services;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    /// <summary>Kept outside the page: a catalog rebuild must not lose what the user is writing.</summary>
    private sealed class ContactDraft
    {
        public string Area = "other", Main = "", Detail = "", Frequency = "";
        public bool Logs = true;
    }
    private readonly ContactDraft bugDraft = new(), ideaDraft = new();

    private sealed record PreparedContact(string Subject, string Message, List<(string, string)> Technical, string[] Errors, bool Attach, string Report);

    private void BuildContactForm(bool bug)
    {
        var draft = bug ? bugDraft : ideaDraft;
        string T(string key, params (string, object?)[] args) => I18n.T("settings.contact." + key, args);
        var form = SettingsSection();
        form.Spacing = 16;

        FrameworkElement Field(string label, Control control)
        {
            AutomationProperties.SetName(control, label);
            var field = new StackPanel { Spacing = 8 };
            field.Children.Add(Ui.Text(label, 14, true));
            field.Children.Add(control);
            return field;
        }
        TextBox Input(string value, string placeholder, Action<string> changed)
        {
            // AcceptsReturn goes before Text: a single-line box keeps only the first line.
            var input = new TextBox { AcceptsReturn = true, Text = value, PlaceholderText = placeholder, TextWrapping = TextWrapping.Wrap, MinHeight = 96, MaxHeight = 220, MaxLength = 4000 };
            ScrollViewer.SetVerticalScrollBarVisibility(input, ScrollBarVisibility.Auto);
            ClayVisuals.StyleInput(input);
            TextChangedEventHandler handler = (_, _) => changed(input.Text);
            input.TextChanged += handler;
            Ui.OnRelease(input, () => input.TextChanged -= handler);
            return input;
        }
        ComboBox Choice(IEnumerable<(string Id, string Label)> options, string selected, Action<string> changed)
        {
            var box = new ComboBox { MinWidth = 240 };
            foreach (var (id, label) in options)
            {
                var item = new ComboBoxItem { Tag = id, Content = label };
                box.Items.Add(item);
                if (id == selected) box.SelectedItem = item;
            }
            if (Ui.IsClay) { box.CornerRadius = new(14); ClayVisuals.StyleFocus(box); }
            SelectionChangedEventHandler handler = (_, _) => { if (box.SelectedItem is ComboBoxItem { Tag: string id }) changed(id); };
            box.SelectionChanged += handler;
            Ui.OnRelease(box, () => box.SelectionChanged -= handler);
            return box;
        }

        var missing = Ui.Text(T("required"), 13);
        missing.Foreground = Ui.Brush(Ui.P.Danger);
        missing.Visibility = Visibility.Collapsed;
        AutomationProperties.SetLiveSetting(missing, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Assertive);
        var status = Ui.Muted("", 13);
        status.TextWrapping = TextWrapping.Wrap;
        status.IsTextSelectionEnabled = true;
        status.Visibility = Visibility.Collapsed;
        AutomationProperties.SetLiveSetting(status, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
        void Say(TextBlock block, string? text = null)
        {
            if (text != null) block.Text = text;
            block.Visibility = Visibility.Visible;
            Microsoft.UI.Xaml.Automation.Peers.FrameworkElementAutomationPeer.CreatePeerForElement(block)?.RaiseAutomationEvent(Microsoft.UI.Xaml.Automation.Peers.AutomationEvents.LiveRegionChanged);
        }

        var main = Input(draft.Main, T(bug ? "whatPlaceholder" : "ideaPlaceholder"), text => { draft.Main = text; missing.Visibility = Visibility.Collapsed; });
        if (bug) form.Children.Add(Field(T("area"), Choice(ContactReport.Areas.Select(area => (area.Id, T("areas." + area.Id))), draft.Area, id => draft.Area = id)));
        form.Children.Add(Field(T(bug ? "what" : "idea"), main));
        form.Children.Add(missing);
        form.Children.Add(Field(T(bug ? "steps" : "purpose"), Input(draft.Detail, T(bug ? "stepsPlaceholder" : "purposePlaceholder"), text => draft.Detail = text)));
        if (bug)
        {
            form.Children.Add(Field(T("frequency"), Choice([("", T("unset")), .. ContactReport.Frequencies.Select(id => (id, T("frequencies." + id)))], draft.Frequency, id => draft.Frequency = id)));
            var logs = new ToggleSwitch { IsOn = draft.Logs, OffContent = "", OnContent = "", MinWidth = 48 };
            AutomationProperties.SetName(logs, T("logs"));
            AutomationProperties.SetHelpText(logs, T("logsDescription"));
            RoutedEventHandler toggled = (_, _) => draft.Logs = logs.IsOn;
            logs.Toggled += toggled;
            Ui.OnRelease(logs, () => logs.Toggled -= toggled);
            form.Children.Add(SettingRow(T("logs"), T("logsDescription"), logs));
        }

        var showFile = Ui.Button(T("showFile"), () => { });
        showFile.Visibility = Visibility.Collapsed;
        string? saved = null;
        RoutedEventHandler reveal = (_, _) => { if (saved != null) Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{saved}\"") { UseShellExecute = true })?.Dispose(); };
        showFile.Click += reveal;
        Ui.OnRelease(showFile, () => showFile.Click -= reveal);

        async Task<PreparedContact> PrepareAsync()
        {
            var subject = ContactReport.Subject(bug, draft.Area, "Windows", I18n.ReleaseLabel(ReleaseInfo.Current.Version), ReleaseInfo.Current.Build.ToString(CultureInfo.InvariantCulture));
            var message = ContactReport.Message(bug
                ? [(T("what"), draft.Main), (T("steps"), draft.Detail), (T("frequency"), draft.Frequency.Length > 0 ? T("frequencies." + draft.Frequency) : "")]
                : [(T("idea"), draft.Main), (T("purpose"), draft.Detail)]);
            var size = root.XamlRoot is { } view ? $"{view.Size.Width:0} × {view.Size.Height:0} @{view.RasterizationScale.ToString("0.##", CultureInfo.InvariantCulture)}" : "";
            var directory = model.Host.LogDirectory;
            bool includeLogs = bug && draft.Logs;
            return await Task.Run(() =>
            {
                var technical = ContactDiagnostics.Technical(bug, size);
                var logs = includeLogs ? ContactDiagnostics.Logs(directory) : [];
                // The current session comes first in the file; its failures are the ones worth quoting.
                var errors = logs.Take(2).SelectMany(log => ContactReport.RecentErrors(log.Item2)).ToArray();
                bool attach = logs.Count > 0 || ContactReport.Mailto(subject, message, technical, []).Truncated;
                return new PreparedContact(subject, message, technical, errors, attach, ContactReport.Report(subject, message, technical, logs));
            });
        }

        async Task SendAsync()
        {
            if (string.IsNullOrWhiteSpace(draft.Main)) { Say(missing); main.Focus(FocusState.Programmatic); return; }
            showFile.Visibility = Visibility.Collapsed;
            Say(status, T("preparing"));
            var message = "";
            try
            {
                var contact = await PrepareAsync();
                message = contact.Message;
                if (contact.Attach)
                {
                    var file = $"openfy-reporte-{DateTime.Now.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture)}.txt";
                    saved = Path.Combine(global::Windows.Storage.UserDataPaths.GetDefault().Downloads, file);
                    await File.WriteAllTextAsync(saved, contact.Report);
                    message = T("attachNote", ("file", file)) + "\n\n" + message;
                    showFile.Visibility = Visibility.Visible;
                    Say(status, T("attach", ("file", file)));
                }
                else Say(status, T("prepared"));
                var draftMail = new Uri(ContactReport.Mailto(contact.Subject, message, contact.Technical, contact.Errors).Url);
                if (!await global::Windows.System.Launcher.LaunchUriAsync(draftMail)) Say(status, T("openFailed", ("address", ContactReport.Address)));
            }
            catch (Exception error)
            {
                SessionLog.Write("contact.prepare", "failed", error: error);
                Say(status, T("prepareFailed"));
            }
        }

        async Task PreviewAsync()
        {
            var contact = await PrepareAsync();
            var text = new TextBox { AcceptsReturn = true, Text = contact.Report, IsReadOnly = true, TextWrapping = TextWrapping.Wrap, FontFamily = new FontFamily("Consolas"), FontSize = 12, Height = 420, Width = 640 };
            ScrollViewer.SetVerticalScrollBarVisibility(text, ScrollBarVisibility.Auto);
            AutomationProperties.SetName(text, T("previewTitle"));
            ClayVisuals.StyleInput(text);
            var dialog = new ContentDialog { XamlRoot = root.XamlRoot, RequestedTheme = ThemeStartup.ElementTheme, Title = T("previewTitle"), Content = text, CloseButtonText = I18n.T("common.close") };
            dialog.Resources["ContentDialogMaxWidth"] = 720d;
            ClayVisuals.StyleDialog(dialog);
            await dialog.ShowAsync();
        }

        var open = Ui.PrimaryButton(T("open"), () => _ = model.RunAsync(SendAsync));
        var preview = Ui.AsyncButton(T("preview"), model, PreviewAsync);
        var actions = Ui.Row(Wrap(open), Wrap(preview), showFile);
        actions.Spacing = 10;
        form.Children.Add(actions);
        form.Children.Add(status);

        var address = Ui.Muted(ContactReport.Address, 13);
        address.IsTextSelectionEnabled = true;
        address.VerticalAlignment = VerticalAlignment.Center;
        var copy = Ui.Button(T("copyAddress"), () =>
        {
            var package = new global::Windows.ApplicationModel.DataTransfer.DataPackage();
            package.SetText(ContactReport.Address);
            global::Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(package);
            Say(status, T("copied"));
        });
        var contactRow = Ui.Row(address, Wrap(copy));
        contactRow.Spacing = 12;
        form.Children.Add(contactRow);

        static UIElement Wrap(Button button) => Ui.IsClay ? ClayVisuals.WrapControl(button) : button;
    }
}
