using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;

namespace Openfy.Windows.Views;

/// <summary>Forms of Friends. The shared session describes them in social/native/forms and WinUI draws each node.</summary>
public sealed partial class MainWindow
{
    private static readonly string[] NativeForms = ["auth", "edit", "privacy", "account", "backup", "moderation", "near", "playlist", "collection", "share"];
    private sealed record FormView(string Route, int Visit, string Title, string Back, bool Busy, FormNode[] Nodes, FormSheet? Sheet);
    private sealed record FormSheet(string Key, string Title, bool Locked, FormNode[] Nodes);
    private sealed record FormOption(string Value, string Label, string? Icon);
    private sealed record FormFace(string Owner, string Name, string? Avatar, string? Color);
    private sealed record FormAction(string Key, string Label, string? Icon, string? Tone, bool Disabled);
    private sealed record FormNode(string Kind, string Key, string? Label, string? Text, string? Style, string? Tone, string? Icon,
        bool Disabled, bool Live, bool Submit, JsonElement Value, int Seq, string? Input, string? Placeholder, double? Max,
        string? Complete, FormOption[]? Options, bool Segmented, string? Owner, string? Name, string? Avatar, string? Banner, string? Color,
        string? Only, string? Media, string? Detail, string[]? Art, string? End, bool Fixed, double Min, double Step, double Length,
        double Duration, double? Elapsed, string? Shown, FormFace? Face, FormAction[]? Actions, FormAction[]? Items, int Size, string? Bits)
    {
        internal double Number => Value.ValueKind == JsonValueKind.Number ? Value.GetDouble() : 0;
        internal string Written => Value.ValueKind == JsonValueKind.String ? Value.GetString()! : "";
    }
    private readonly Dictionary<string, FormView> friendsForms = [];
    private NativeForm? nativeForm;

    private void ApplyForm(FormView form)
    {
        friendsForms[form.Route] = form;
        if (nativeForm?.Route == form.Route) nativeForm.Apply(form);
        else if (savedPage?.Form?.Route == form.Route) savedPage.Form.Apply(form);
    }

    private void FormInput(string route, string key, object? value = null, int? seq = null) =>
        PostSocial(new { action = "input", target = route, key, data = value, seq, visit = socialVisit });

    private static string? FormGlyph(string? icon) => icon switch
    {
        "back" => "\uE72B", "next" => "\uE72A", "retry" => "\uE72C", "lock" => "\uE72E", "globe" => "\uE774", "mail" => "\uE715",
        "check" => "\uE73E", "close" => "\uE711", "search" => "\uE721", "share" => "\uE72D", "copy" => "\uE8C8", "play" => "\uE768",
        "trash" => "\uE74D", "stop" => "\uE71A", "camera" => "\uE722", "image" => "\uE91B", "eye" => "\uE7B3", "heart" => "\uEB52",
        "music" => "\uE8D6", "plus" => "\uE710", "reset" => "\uE7A7", "up" => "\uE70E", "down" => "\uE70D",
        "qr" => "\uED14", "flag" => "\uE7C1", "bookmark" => "\uE8A4", "shuffle" => "\uE8B1", "edit" => "\uE70F", "download" => "\uE896", "logout" => "\uF3B1", _ => null
    };

    private sealed partial class NativeForm
    {
        private sealed record Part(string Kind, FrameworkElement View, Action<FormNode> Update);
        internal string Route { get; }
        private readonly MainWindow window;
        private readonly Button back;
        private readonly TextBlock title;
        private readonly ProgressBar busy = new() { IsIndeterminate = true, Visibility = Visibility.Collapsed };
        private readonly StackPanel notices = new() { Spacing = 8 }, body = new() { Spacing = 14 };
        private readonly ProgressRing waiting = new() { IsActive = true, Width = 32, Height = 32 };
        private readonly Dictionary<string, Part> parts = [];
        private (bool, bool, string, string) noticed;
        private FormNode[] nodes = [];
        private ProfileBrushes? Colors => window.FormColors;

        internal NativeForm(MainWindow window, string route, StackPanel content)
        {
            (this.window, Route) = (window, route);
            back = window.FriendButton("", "form.back", () => window.FriendsCommand("back"));
            title = window.FriendsHeading("", 25);
            AutomationProperties.SetHeadingLevel(title, AutomationHeadingLevel.Level1);
            AutomationProperties.SetName(busy, "Actualizando");
            AutomationProperties.SetAutomationId(body, "friends.form." + route);
            back.Visibility = Visibility.Collapsed;
            foreach (var item in new UIElement[] { back, title, busy, notices, waiting, body }) content.Children.Add(item);
        }

        internal void Show(FriendsView view)
        {
            var next = (view.Lost, view.Paused, view.Error, view.Notice);
            if (noticed == next) return;
            noticed = next;
            notices.Children.Clear();
            window.FriendsNotices(view, notices, Colors);
        }

        internal void Apply(FormView form)
        {
            waiting.IsActive = false;
            waiting.Visibility = Visibility.Collapsed;
            back.Visibility = Visibility.Visible;
            SetLabel(back, form.Back, "\uE72B");
            title.Text = form.Title;
            busy.Visibility = form.Busy ? Visibility.Visible : Visibility.Collapsed;
            nodes = form.Nodes;
            Arrange(body, parts, nodes);
            ShowSheet(form.Sheet);
        }

        private void Arrange(StackPanel body, Dictionary<string, Part> parts, FormNode[] nodes)
        {
            var kinds = nodes.ToDictionary(n => n.Key, n => n.Kind);
            foreach (var (key, part) in parts.ToArray())
            {
                if (kinds.GetValueOrDefault(key) == part.Kind) continue;
                body.Children.Remove(part.View);
                Ui.ReleaseTree(part.View, permanent: true);
                parts.Remove(key);
            }
            // Controls that stay are never moved, so the field being written keeps its focus and caret.
            for (int i = 0; i < nodes.Length; i++)
            {
                var node = nodes[i];
                if (!parts.TryGetValue(node.Key, out var part))
                {
                    part = parts[node.Key] = Create(node);
                    AutomationProperties.SetAutomationId(part.View, "friends.form." + node.Key);
                    body.Children.Insert(i, part.View);
                }
                else if (body.Children[i] != part.View)
                {
                    body.Children.Remove(part.View);
                    body.Children.Insert(i, part.View);
                }
                part.Update(node);
            }
        }

        private void SetLabel(Button button, string label, string? glyph)
        {
            AutomationProperties.SetName(button, label);
            var text = new TextBlock { Text = label, TextWrapping = TextWrapping.Wrap };
            if (glyph == null) { button.Content = text; return; }
            button.Content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8,
                Children = { new FontIcon { Glyph = glyph, FontSize = 15 }, text } };
        }

        private void Submit()
        {
            if (nodes.FirstOrDefault(n => n.Submit && !n.Disabled) is { } node) window.FormInput(Route, node.Key);
        }

        private Part Create(FormNode node) => node.Kind switch
        {
            "button" => CreateButton(node),
            "field" => CreateField(node),
            "toggle" => CreateToggle(node),
            "select" => node.Segmented ? CreateSegments(node) : CreateSelect(node),
            "details" => CreateDetails(node),
            "progress" => CreateProgress(node),
            "portrait" => CreatePortrait(node),
            "crop" => CreateCrop(node),
            "row" => CreateRow(node),
            "slider" => CreateSlider(node),
            "color" => CreateColor(node),
            "clip" => CreateClip(node),
            "actions" => CreateActions(node),
            "code" => CreateCode(node),
            "qr" => CreateQr(node),
            "cover" => CreateCover(node),
            _ => CreateText(node)
        };

        private Part CreateText(FormNode node)
        {
            var text = node.Style switch { "heading" => window.FriendsHeading("", 18), "hint" => window.FriendsHint(""), _ => Ui.Text("", 14) };
            text.TextWrapping = TextWrapping.Wrap;
            if (node.Style == "error") text.Foreground = Colors?.Danger ?? Ui.Brush(Ui.P.Danger);
            else if (node.Style != "hint" && Colors != null) text.Foreground = Colors.Text;
            if (node.Style == "heading") AutomationProperties.SetHeadingLevel(text, AutomationHeadingLevel.Level2);
            if (node.Live) AutomationProperties.SetLiveSetting(text, AutomationLiveSetting.Polite);
            FrameworkElement view = node.Style == "note" ? new Border { Child = text, Padding = new(14), CornerRadius = new(Ui.IsMinimal ? 4 : 13),
                Background = Colors?.Lift ?? Ui.Brush(Ui.P.Raised) } : text;
            return new(node.Kind, view, n => text.Text = n.Text ?? "");
        }

        private Part CreateButton(FormNode node)
        {
            bool flat = node.Tone == "link";
            var button = window.FriendButton("", "form." + node.Key, () => window.FormInput(Route, node.Key), node.Tone == "primary");
            button.MinHeight = 40;
            if (flat)
            {
                button.Background = Ui.Brush("#00000000");
                button.BorderThickness = new(0);
                button.HorizontalAlignment = HorizontalAlignment.Left;
                button.Padding = new(0, 6, 8, 6);
            }
            else button.HorizontalAlignment = HorizontalAlignment.Stretch;
            if (node.Tone == "danger")
                button.Foreground = Colors?.Danger ?? Ui.Brush(Ui.P.Danger);
            string? shown = null;
            return new(node.Kind, button, n =>
            {
                button.IsEnabled = !n.Disabled;
                if (shown == n.Label) return;
                shown = n.Label;
                SetLabel(button, n.Label ?? "", FormGlyph(n.Icon));
            });
        }

        // The value returns only when it already includes the last keystroke, so a slow answer never undoes typing.
        private Part CreateField(FormNode node)
        {
            int seq = 0;
            string known = "";
            void Typed(string value)
            {
                if (value == known) return;
                known = value;
                window.FormInput(Route, node.Key, value, ++seq);
            }
            void Enter(object sender, KeyRoutedEventArgs e)
            {
                if (e.Key != global::Windows.System.VirtualKey.Enter) return;
                e.Handled = true;
                Submit();
            }
            if (node.Input == "password")
            {
                var secret = new PasswordBox { MaxLength = (int)(node.Max ?? 0), Padding = new(12, 10, 12, 10), CornerRadius = new(Ui.IsMinimal ? 4 : 12),
                    PasswordRevealMode = PasswordRevealMode.Peek };
                Paint(secret);
                secret.PasswordChanged += (_, _) => Typed(secret.Password);
                secret.KeyDown += Enter;
                return new(node.Kind, secret, n =>
                {
                    secret.Header = Caption(n.Label);
                    secret.IsEnabled = !n.Disabled;
                    // A password comes back without a value: only an empty one clears the box.
                    if (n.Value.ValueKind != JsonValueKind.String || n.Seq < seq || n.Written == known) return;
                    seq = n.Seq;
                    secret.Password = known = n.Written;
                });
            }
            bool many = node.Input == "multiline";
            var box = new TextBox { MaxLength = (int)(node.Max ?? 0), MinHeight = many ? 92 : 0, Padding = new(12, 10, 12, 10), CornerRadius = new(Ui.IsMinimal ? 4 : 12),
                AcceptsReturn = many, TextWrapping = many ? TextWrapping.Wrap : TextWrapping.NoWrap,
                IsSpellCheckEnabled = many || node.Input == "text", PlaceholderText = node.Placeholder ?? "",
                PlaceholderForeground = Colors?.Muted ?? Ui.Brush(Ui.P.TextMuted) };
            if (node.Input == "email")
                box.InputScope = new InputScope { Names = { new InputScopeName(InputScopeNameValue.EmailSmtpAddress) } };
            Paint(box);
            // WinUI separates lines with \r.
            box.TextChanged += (_, _) => Typed(box.Text.Replace("\r\n", "\n").Replace('\r', '\n'));
            if (!many) box.KeyDown += Enter;
            return new(node.Kind, box, n =>
            {
                box.Header = Caption(n.Label);
                box.IsEnabled = !n.Disabled;
                if (n.Seq < seq || n.Written == known) return;
                seq = n.Seq;
                box.Text = known = n.Written;
                box.SelectionStart = box.Text.Length;
            });
        }

        private TextBlock Caption(string? text)
        {
            var block = window.FriendsHint(text ?? "", 13);
            block.TextWrapping = TextWrapping.Wrap;
            return block;
        }

        private void Paint(Control box)
        {
            if (Colors is not { } colors) return;
            box.Background = colors.Lift;
            box.Foreground = colors.Text;
            box.BorderBrush = colors.Hairline;
            foreach (string state in new[] { "", "Focused", "PointerOver" })
            {
                box.Resources["TextControlBackground" + state] = colors.Lift;
                box.Resources["TextControlForeground" + state] = colors.Text;
                box.Resources["TextControlPlaceholderForeground" + state] = colors.Muted;
                box.Resources["TextControlBorderBrush" + state] = state == "Focused" ? colors.Text : colors.Hairline;
            }
        }

        private Part CreateToggle(FormNode node)
        {
            bool known = false;
            var toggle = new ToggleSwitch { OnContent = "", OffContent = "", MinWidth = 0, HorizontalAlignment = HorizontalAlignment.Right };
            var label = Ui.Text("", 14);
            label.TextWrapping = TextWrapping.Wrap;
            if (Colors != null) label.Foreground = Colors.Text;
            toggle.Toggled += (_, _) =>
            {
                if (toggle.IsOn == known) return;
                known = toggle.IsOn;
                window.FormInput(Route, node.Key, known);
            };
            var line = FriendsLine(label, toggle);
            return new(node.Kind, line, n =>
            {
                label.Text = n.Label ?? "";
                AutomationProperties.SetName(toggle, n.Label ?? "");
                toggle.IsEnabled = !n.Disabled;
                toggle.IsOn = known = n.Value.ValueKind == JsonValueKind.True;
            });
        }

        private Part CreateSelect(FormNode node)
        {
            string known = "", shown = "";
            var box = new ComboBox { HorizontalAlignment = HorizontalAlignment.Stretch, MinHeight = 41, CornerRadius = new(Ui.IsMinimal ? 4 : 12) };
            if (Colors != null) { box.Background = Colors.Lift; box.Foreground = Colors.Text; box.BorderBrush = Colors.Hairline; }
            box.SelectionChanged += (_, _) =>
            {
                if (box.SelectedItem is not ComboBoxItem { Tag: string value } || value == known) return;
                known = value;
                window.FormInput(Route, node.Key, value);
            };
            return new(node.Kind, box, n =>
            {
                var options = n.Options ?? [];
                box.Header = Caption(n.Label);
                box.IsEnabled = !n.Disabled;
                known = n.Written;
                string list = string.Join('\n', options.Select(o => o.Value + "\t" + o.Label));
                if (shown != list)
                {
                    shown = list;
                    box.Items.Clear();
                    foreach (var option in options) box.Items.Add(new ComboBoxItem { Content = option.Label, Tag = option.Value });
                }
                box.SelectedIndex = Array.FindIndex(options, o => o.Value == known);
            });
        }

        private Part CreateSegments(FormNode node)
        {
            var options = node.Options ?? [];
            var row = new Grid { ColumnSpacing = 8 };
            var panel = new StackPanel { Spacing = 6, Children = { Caption(node.Label), row } };
            string known = "";
            var choices = options.Select((option, i) =>
            {
                var choice = new RadioButton { GroupName = "friends.form." + Route + "." + node.Key, Tag = option.Value, MinWidth = 0,
                    Content = option.Label };
                if (Colors != null) choice.Foreground = Colors.Text;
                AutomationProperties.SetAutomationId(choice, "friends.form." + node.Key + "." + option.Value);
                choice.Checked += (_, _) =>
                {
                    if (known == option.Value) return;
                    known = option.Value;
                    window.FormInput(Route, node.Key, known);
                };
                row.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
                Grid.SetColumn(choice, i);
                row.Children.Add(choice);
                return choice;
            }).ToArray();
            return new(node.Kind, panel, n =>
            {
                known = n.Written;
                foreach (var choice in choices)
                {
                    choice.IsEnabled = !n.Disabled;
                    choice.IsChecked = (string)choice.Tag == known;
                }
            });
        }

        private Part CreateDetails(FormNode node)
        {
            var text = window.FriendsHint("", 14);
            text.TextWrapping = TextWrapping.Wrap;
            var view = new Expander { Content = text, HorizontalAlignment = HorizontalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Left };
            if (Colors is { } colors)
            {
                view.Resources["ExpanderHeaderBackground"] = view.Resources["ExpanderContentBackground"] = colors.Lift;
                view.Resources["ExpanderHeaderForeground"] = colors.Text;
            }
            return new(node.Kind, view, n => { view.Header = n.Label; text.Text = n.Text ?? ""; });
        }

        private static Part CreateProgress(FormNode node)
        {
            var bar = new ProgressBar { IsIndeterminate = true };
            return new(node.Kind, bar, n => AutomationProperties.SetName(bar, n.Label ?? ""));
        }
    }
}
