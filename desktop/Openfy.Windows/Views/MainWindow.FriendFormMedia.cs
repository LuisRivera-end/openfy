using System.Runtime.InteropServices.WindowsRuntime;
using System.Text.Json;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Openfy.Core;
using Openfy.Windows.Services;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.Storage;
using Windows.Storage.Pickers;

namespace Openfy.Windows.Views;

/// <summary>Pictures, dialogs, song clip and background controls of the native forms of Friends.</summary>
public sealed partial class MainWindow
{
    private readonly Dictionary<(string Kind, string Owner, string Id), List<Image>> formArt = [];
    private SocialMedia? pickedMedia;
    private bool pickingMedia;

    private void WantFormMedia(Image image, string kind, string owner, string id)
    {
        var key = (kind, owner, id);
        if (!formArt.TryGetValue(key, out var waiting)) formArt[key] = waiting = [];
        waiting.Add(image);
        PostSocial(new { action = "media", kind, visit = socialVisit, owner, id, expanded = kind == "banner" && WindowsIntegration.AnimationsEnabled });
    }

    private async Task ShowFormMediaAsync(JsonElement m, bool avatar, string owner, string id)
    {
        if (!formArt.Remove((avatar ? "avatar" : "banner", owner, id), out var images)) return;
        var parts = m.GetProperty("parts").EnumerateArray().Take(60).Select(x => x.GetString()!).ToArray();
        if (parts.Length == 0 || parts.Sum(x => x.Length) > 1_500_000) return;
        async Task<BitmapImage> Decode(int index)
        {
            using var bytes = new MemoryStream(Convert.FromBase64String(parts[index]));
            using var input = bytes.AsRandomAccessStream();
            var bitmap = new BitmapImage { DecodePixelWidth = avatar ? 256 : 1080 };
            await bitmap.SetSourceAsync(input);
            return bitmap;
        }
        var first = await Decode(0);
        foreach (var image in images)
        {
            image.Source = first;
            if (parts.Length == 1 || !WindowsIntegration.AnimationsEnabled) continue;
            int index = 0;
            bool decoding = false;
            var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1 / Math.Clamp(m.GetProperty("fps").GetDouble(), 1, 10)) };
            timer.Tick += async (_, _) =>
            {
                if (!image.IsLoaded) { timer.Stop(); return; }
                if (decoding || !model.MainWindowVisible) return;
                decoding = true;
                try { image.Source = await Decode(index = (index + 1) % parts.Length); }
                catch { timer.Stop(); }
                finally { decoding = false; }
            };
            timer.Start();
        }
    }

    private async Task PickFormMediaAsync(bool banner)
    {
        if (pickingMedia || nativeForm is not { } form) return;
        pickingMedia = true;
        try
        {
            var picker = new FileOpenPicker { SuggestedStartLocation = PickerLocationId.PicturesLibrary };
            foreach (var type in banner ? SocialMedia.Photos.Concat(SocialMedia.Videos) : SocialMedia.Photos) picker.FileTypeFilter.Add(type);
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WindowsIntegration.Handle(this));
            if (await picker.PickSingleFileAsync() is { } file && form == nativeForm) await OpenFormMediaAsync(file, banner);
        }
        finally { pickingMedia = false; }
    }

    internal async Task OpenFormMediaAsync(StorageFile file, bool banner)
    {
        if (nativeForm is not { } form) return;
        try
        {
            var media = await SocialMedia.OpenAsync(file, banner);
            if (form != nativeForm) { media.Dispose(); return; }
            ReleaseFormMedia();
            pickedMedia = media;
            FormInput(form.Route, "@picked", new { animated = media.Animated });
        }
        catch (SocialMediaException ex) { FormInput(form.Route, "@picked", new { error = ex.Message }); }
    }

    private void ReleaseFormMedia()
    {
        pickedMedia?.Dispose();
        pickedMedia = null;
    }

    private sealed partial class NativeForm
    {
        private FormSheet? sheet;
        private ContentDialog? dialog;
        private bool closing;
        private readonly Dictionary<string, Part> sheetParts = [];
        private StackPanel? sheetBody;
        private ScrollViewer? sheetScroll;
        private TextBlock? sheetTitle;
        private readonly List<Action> releases = [];

        private void ShowSheet(FormSheet? next)
        {
            bool moved = sheet?.Key != next?.Key;
            sheet = next;
            if (next == null)
            {
                if (dialog == null || closing) return;
                closing = true;
                dialog.Hide();
                return;
            }
            if (dialog == null) { _ = PresentAsync(); return; }
            if (closing) return;
            sheetTitle!.Text = next.Title;
            AutomationProperties.SetName(dialog, next.Title);
            Arrange(sheetBody!, sheetParts, next.Nodes);
            if (moved) sheetScroll!.ChangeView(null, 0, null, true);
        }

        private async Task PresentAsync()
        {
            while (sheet is { } shown && window.root.XamlRoot != null)
            {
                sheetBody = new StackPanel { Spacing = 12, Padding = new(0, 0, 14, 4) };
                sheetScroll = new ScrollViewer { Content = sheetBody, HorizontalScrollMode = ScrollMode.Disabled, MinWidth = Math.Min(440, Math.Max(280, window.root.ActualWidth - 120)), MaxWidth = 520, MaxHeight = 560,
                    HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
                sheetTitle = Ui.Heading(shown.Title, 20);
                var current = dialog = new ContentDialog { XamlRoot = window.root.XamlRoot, Title = sheetTitle, Content = sheetScroll, CloseButtonText = "Cerrar",
                    RequestedTheme = window.root.RequestedTheme };
                AutomationProperties.SetName(current, shown.Title);
                AutomationProperties.SetAutomationId(sheetBody, "friends.form.sheet");
                ClayVisuals.StyleDialog(current);
                Arrange(sheetBody, sheetParts, shown.Nodes);
                // The session decides when a dialog ends, because a change may still be on its way.
                current.Closing += (_, e) =>
                {
                    if (closing) return;
                    e.Cancel = true;
                    window.FormInput(Route, "@dismiss");
                };
                try { await current.ShowAsync(); }
                catch (Exception) when (sheet != null)
                {
                    // Another dialog of the app is open.
                    sheet = null;
                    window.FormInput(Route, "@dismiss");
                }
                closing = false;
                dialog = null;
                foreach (var release in releases) release();
                releases.Clear();
                Ui.ReleaseTree(sheetScroll, permanent: true);
                sheetParts.Clear();
                sheetBody = null;
            }
            window.ReleaseFormMedia();
        }

        internal void Close()
        {
            ShowSheet(null);
            if (dialog == null) window.ReleaseFormMedia();
            window.formArt.Clear();
        }

        /// <summary>The dialog floats over the app, so it never takes the palette of a profile.</summary>
        private static Border Rounded(FrameworkElement child, double radius) =>
            new() { Child = child, CornerRadius = new(Ui.IsMinimal ? Math.Min(radius, 4) : radius) };

        private Part CreatePortrait(FormNode node)
        {
            bool banner = node.Only != "avatar", avatar = node.Only != "banner";
            var view = new Grid();
            string shownBanner = "", shownAvatar = "";
            Image? cover = null, photo = null;
            Grid? back = null, face = null;
            TextBlock? initial = null;
            if (banner)
            {
                cover = new Image { Stretch = Stretch.UniformToFill, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
                back = new Grid { Children = { cover } };
                var frame = Rounded(back, 16);
                frame.VerticalAlignment = VerticalAlignment.Top;
                // Banners are always three times as wide as they are tall.
                view.SizeChanged += (_, e) => frame.Height = e.NewSize.Width / 3;
                if (node.Only == null) frame.Margin = new(0, 0, 0, 44);
                view.Children.Add(frame);
            }
            if (avatar)
            {
                double size = node.Only == null ? 96 : 256;
                initial = Ui.Text("", size * .4, true);
                initial.Foreground = Ui.Brush(Ui.P.OnAccent);
                initial.HorizontalAlignment = HorizontalAlignment.Center;
                initial.VerticalAlignment = VerticalAlignment.Center;
                photo = new Image { Stretch = Stretch.UniformToFill };
                face = new Grid { Width = size, Height = size, CornerRadius = new(size / 2), Background = Ui.Brush(Ui.P.Accent), Children = { initial, photo },
                    HorizontalAlignment = node.Only == null ? HorizontalAlignment.Left : HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom,
                    Margin = node.Only == null ? new(18, 0, 0, 0) : new(0) };
                view.Children.Add(face);
            }
            var buttons = new List<Button>();
            if (node.Only == null)
            {
                Button Edit(string label, string value, double size)
                {
                    var button = window.FriendIcon(label, "\uE722", "form." + node.Key + "." + value, () => window.FormInput(Route, node.Key, value));
                    BannerControl(button);
                    ((FontIcon)button.Content).Foreground = Ui.Brush("#FFFFFF");
                    button.Width = button.Height = size;
                    buttons.Add(button);
                    return button;
                }
                var change = Edit("Cambiar banner", "banner", 40);
                change.HorizontalAlignment = HorizontalAlignment.Right;
                change.VerticalAlignment = VerticalAlignment.Top;
                change.Margin = new(0, 12, 12, 0);
                view.Children.Add(change);
                var picture = Edit("Cambiar foto de perfil", "avatar", 36);
                picture.HorizontalAlignment = HorizontalAlignment.Left;
                picture.VerticalAlignment = VerticalAlignment.Bottom;
                picture.Margin = new(84, 0, 0, 0);
                picture.Background = Ui.Brush("#0E1016E0");
                view.Children.Add(picture);
            }
            return new(node.Kind, view, n =>
            {
                foreach (var button in buttons) button.IsEnabled = !n.Disabled;
                if (back != null) back.Background = Ui.Gradient(Palette.NormalizeSeed(n.Color) ?? "#30343B", "#11171F");
                if (initial != null) initial.Text = System.Globalization.StringInfo.GetNextTextElement(n.Name ?? "").ToUpperInvariant();
                void Load(Image? image, string kind, string? id, ref string shown)
                {
                    if (image == null || shown == (id ?? "")) return;
                    shown = id ?? "";
                    image.Source = null;
                    if (id != null) window.WantFormMedia(image, kind, n.Owner!, id);
                }
                Load(cover, "banner", n.Banner, ref shownBanner);
                Load(photo, "avatar", n.Avatar, ref shownAvatar);
            });
        }

        private Part CreateRow(FormNode node)
        {
            var title = Ui.Text("", 14, true);
            title.TextTrimming = TextTrimming.CharacterEllipsis;
            var detail = Ui.Muted("", 12);
            detail.TextTrimming = TextTrimming.CharacterEllipsis;
            if (Colors != null && sheetBody == null) { title.Foreground = Colors.Text; detail.Foreground = Colors.Muted; }
            var words = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center, Children = { title, detail } };
            var art = new Grid { Width = 44, Height = 44, CornerRadius = new(Ui.IsMinimal ? 2 : 8),
                Background = Colors != null && sheetBody == null ? Colors.Lift : Ui.Brush(Ui.P.Raised) };
            Action<string, string>? showFace = null;
            if (node.Face is { } who)
            {
                var (face, show) = CreateFace(who, 44);
                art.CornerRadius = new(22);
                art.Children.Add(face);
                showFace = show;
            }
            var lead = new FontIcon { FontSize = 18, Foreground = title.Foreground };
            var end = new FontIcon { FontSize = 14, Foreground = detail.Foreground };
            var line = new Grid { ColumnSpacing = 12, ColumnDefinitions = { new() { Width = GridLength.Auto }, new() { Width = new(1, GridUnitType.Star) }, new() { Width = GridLength.Auto } },
                Children = { art, words, end } };
            Grid.SetColumn(words, 1);
            Grid.SetColumn(end, 2);
            var button = window.FriendButton("", "form." + node.Key, () => window.FormInput(Route, node.Key));
            button.Content = line;
            button.HorizontalAlignment = HorizontalAlignment.Stretch;
            button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            button.Background = Ui.Brush("#00000000");
            button.BorderThickness = new(0);
            button.Padding = new(8, 6, 8, 6);
            button.MinHeight = 48;
            button.Resources["ButtonBackgroundDisabled"] = button.Background;
            var tools = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
            var view = new Grid { ColumnDefinitions = { new() { Width = new(1, GridUnitType.Star) }, new() { Width = GridLength.Auto } }, Children = { button, tools } };
            Grid.SetColumn(tools, 1);
            var paint = ActionButtons(tools, item => window.FriendIcon(item.Label, FormGlyph(item.Icon) ?? "", "form." + item.Key, () => window.FormInput(Route, item.Key)),
                (action, item) => { ((FontIcon)action.Content).Glyph = FormGlyph(item.Icon) ?? ""; AutomationProperties.SetName(action, item.Label); ToolTipService.SetToolTip(action, item.Label); });
            string[]? shown = null;
            return new(node.Kind, view, n =>
            {
                title.Text = n.Label ?? "";
                detail.Text = n.Detail ?? "";
                detail.Visibility = string.IsNullOrEmpty(n.Detail) ? Visibility.Collapsed : Visibility.Visible;
                AutomationProperties.SetName(button, string.IsNullOrEmpty(n.Detail) ? n.Label ?? "" : n.Label + ", " + n.Detail);
                button.IsEnabled = !n.Disabled;
                line.Opacity = n.Disabled ? .45 : 1;
                button.IsHitTestVisible = button.IsTabStop = !n.Fixed;
                lead.Glyph = FormGlyph(n.Icon) ?? "";
                end.Glyph = n.End == "next" ? "\uE76C" : FormGlyph(n.End) ?? "";
                paint(n.Actions ?? []);
                if (n.Face is { } person) { showFace?.Invoke(person.Name, person.Avatar ?? ""); return; }
                var urls = n.Art ?? [];
                if (shown != null && shown.SequenceEqual(urls)) return;
                shown = urls;
                ShowArt(art, lead, urls, 44, () => shown == urls);
            });
        }

        private static void ShowArt(Grid art, FontIcon lead, string[] urls, double size, Func<bool> current)
        {
            art.Children.Clear();
            art.Children.Add(lead);
            int attempt = 0;
            void Next()
            {
                if (!current() || attempt >= urls.Length || !Uri.TryCreate(urls[attempt++], UriKind.Absolute, out var uri) || uri.Scheme != "https") return;
                var bitmap = new BitmapImage { DecodePixelWidth = (int)(size * 2), UriSource = uri };
                var image = Ui.Image(size);
                bitmap.ImageFailed += (_, _) => { art.Children.Remove(image); Next(); };
                image.Source = bitmap;
                art.Children.Add(image);
            }
            Next();
        }

        private (Grid View, Action<string, string> Show) CreateFace(FormFace face, double size)
        {
            var initial = Ui.Text("", size * .4, true);
            initial.Foreground = Ui.Brush("#FFFFFF");
            initial.HorizontalAlignment = HorizontalAlignment.Center;
            initial.VerticalAlignment = VerticalAlignment.Center;
            var photo = new Image { Stretch = Stretch.UniformToFill };
            string? shown = null;
            var view = new Grid { Width = size, Height = size, CornerRadius = new(size / 2), Children = { initial, photo },
                Background = Ui.Gradient(Palette.NormalizeSeed(face.Color) ?? "#29976E", "#11171F") };
            return (view, (name, avatar) =>
            {
                initial.Text = System.Globalization.StringInfo.GetNextTextElement(name).ToUpperInvariant();
                if (shown == avatar) return;
                shown = avatar;
                photo.Source = null;
                if (avatar.Length > 0) window.WantFormMedia(photo, "avatar", face.Owner, avatar);
            });
        }

        /// <summary>Buttons stay in place while their state changes, so the keyboard keeps its position.</summary>
        private static Action<FormAction[]> ActionButtons(Panel panel, Func<FormAction, Button> create, Action<Button, FormAction> update)
        {
            FormAction[] shown = [];
            return items =>
            {
                if (!shown.Select(x => (x.Key, x.Tone)).SequenceEqual(items.Select(x => (x.Key, x.Tone))))
                {
                    panel.Children.Clear();
                    foreach (var item in items) panel.Children.Add(create(item));
                    shown = [];
                }
                for (int i = 0; i < items.Length; i++)
                {
                    if (i < shown.Length && shown[i] == items[i]) continue;
                    var button = (Button)panel.Children[i];
                    button.IsEnabled = !items[i].Disabled;
                    update(button, items[i]);
                }
                shown = items;
            };
        }

        private Part CreateActions(FormNode node)
        {
            var panel = new CollectionWrapPanel(8, 8);
            var paint = ActionButtons(panel, item =>
            {
                var button = window.FriendButton("", "form." + item.Key, () => window.FormInput(Route, item.Key), item.Tone == "primary");
                if (item.Tone == "danger") button.Foreground = Colors?.Danger ?? Ui.Brush(Ui.P.Danger);
                return button;
            }, (button, item) => SetLabel(button, item.Label, FormGlyph(item.Icon)));
            return new(node.Kind, panel, n => paint(n.Items ?? []));
        }

        private Part CreateCode(FormNode node)
        {
            var text = new TextBlock { FontFamily = new("Consolas"), FontSize = 14, LineHeight = 21, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true,
                Foreground = Colors?.Text ?? Ui.Brush(Ui.P.Text) };
            var view = new Border { Child = text, Padding = new(14), CornerRadius = new(Ui.IsMinimal ? 4 : 12), Background = Colors?.Lift ?? Ui.Brush(Ui.P.Raised) };
            return new(node.Kind, view, n => { text.Text = n.Text ?? ""; AutomationProperties.SetName(text, n.Label + ": " + n.Text); });
        }

        /// <summary>Always dark on white with its quiet zone, so any camera reads it in any theme.</summary>
        private static Part CreateQr(FormNode node)
        {
            var image = new Image { Width = 232, Height = 232, Stretch = Stretch.Uniform };
            var view = new Border { Child = image, Background = Ui.Brush("#FFFFFF"), CornerRadius = new(Ui.IsMinimal ? 4 : 14), HorizontalAlignment = HorizontalAlignment.Center };
            string shown = "";
            return new(node.Kind, view, n =>
            {
                AutomationProperties.SetName(image, n.Label ?? "");
                if (shown == n.Bits || n.Size is < 21 or > 177 || n.Bits?.Length != n.Size * n.Size) return;
                shown = n.Bits;
                const int cell = 8;
                int side = (n.Size + 8) * cell;
                var pixels = new byte[side * side * 4];
                Array.Fill(pixels, (byte)255);
                for (int y = 0; y < n.Size * cell; y++)
                    for (int x = 0; x < n.Size * cell; x++)
                        if (shown[y / cell * n.Size + x / cell] == '1')
                            pixels.AsSpan(((y + 4 * cell) * side + x + 4 * cell) * 4, 3).Clear();
                var bitmap = new WriteableBitmap(side, side);
                using (var output = bitmap.PixelBuffer.AsStream()) output.Write(pixels);
                image.Source = bitmap;
            });
        }

        private Part CreateCover(FormNode node)
        {
            var kicker = Ui.Text("", 13, true);
            kicker.Foreground = Colors?.Accent ?? Ui.Brush(Ui.P.Accent);
            var detail = window.FriendsHint("", 14);
            kicker.TextWrapping = detail.TextWrapping = TextWrapping.Wrap;
            var art = new Grid { Width = 104, Height = 104, CornerRadius = new(Ui.IsMinimal ? 4 : 14), Background = Colors?.Lift ?? Ui.Brush(Ui.P.Raised) };
            var lead = new FontIcon { Glyph = FormGlyph("music"), FontSize = 32, Foreground = detail.Foreground };
            var words = new StackPanel { Spacing = 4, VerticalAlignment = VerticalAlignment.Center, Children = { kicker, detail } };
            var view = new Grid { ColumnSpacing = 16, ColumnDefinitions = { new() { Width = GridLength.Auto }, new() { Width = new(1, GridUnitType.Star) } }, Children = { art, words } };
            Grid.SetColumn(words, 1);
            string[]? shown = null;
            return new(node.Kind, view, n =>
            {
                kicker.Text = n.Text ?? "";
                detail.Text = n.Detail ?? "";
                var urls = n.Art ?? [];
                if (shown != null && shown.SequenceEqual(urls)) return;
                shown = urls;
                ShowArt(art, lead, urls, 104, () => shown == urls);
            });
        }

        private Part CreateSlider(FormNode node)
        {
            double known = node.Number;
            var slider = new Slider { Minimum = node.Min, Maximum = node.Max ?? 100, StepFrequency = node.Step, SmallChange = node.Step, LargeChange = node.Step * 4 };
            slider.ValueChanged += (_, e) =>
            {
                if (Math.Abs(e.NewValue - known) < 1e-6) return;
                known = e.NewValue;
                window.FormInput(Route, node.Key, known);
            };
            return new(node.Kind, slider, n =>
            {
                slider.Header = Caption(n.Label);
                AutomationProperties.SetName(slider, n.Label ?? "");
                slider.IsEnabled = !n.Disabled;
                known = n.Number;
                slider.Value = known;
            });
        }

        private Part CreateColor(FormNode node)
        {
            string known = "";
            var swatch = new Border { Width = 26, Height = 26, CornerRadius = new(13), BorderThickness = new(1), BorderBrush = Ui.Brush("#FFFFFF55") };
            var picker = new ColorPicker { IsAlphaEnabled = false, IsMoreButtonVisible = false, IsColorChannelTextInputVisible = false, ColorSpectrumShape = ColorSpectrumShape.Ring };
            picker.ColorChanged += (_, e) =>
            {
                string next = $"#{e.NewColor.R:x2}{e.NewColor.G:x2}{e.NewColor.B:x2}";
                if (next == known) return;
                known = next;
                swatch.Background = Ui.Brush(next);
                window.FormInput(Route, node.Key, next);
            };
            var button = new DropDownButton { Content = swatch, Flyout = new Flyout { Content = picker }, CornerRadius = new(Ui.IsMinimal ? 4 : 12) };
            var label = Ui.Text(node.Label ?? "", 14);
            if (Colors != null) { label.Foreground = Colors.Text; button.Background = Colors.Lift; }
            return new(node.Kind, FriendsLine(label, button), n =>
            {
                AutomationProperties.SetName(button, n.Label + ", " + n.Written);
                button.IsEnabled = !n.Disabled;
                if (n.Written == known || n.Written.Length != 7) return;
                known = n.Written;
                swatch.Background = Ui.Brush(known);
                picker.Color = ArtistThemes.Color(known);
            });
        }

        private Part CreateClip(FormNode node)
        {
            const double Height = 44;
            double known = -1;
            bool held = false;
            FormNode current = node;
            var head = new Border { Background = Ui.Brush("#FFFFFF66"), HorizontalAlignment = HorizontalAlignment.Left, Width = 0 };
            var piece = new Border { Background = Ui.Brush(Ui.P.Accent), HorizontalAlignment = HorizontalAlignment.Left, Child = head, CornerRadius = new(Ui.IsMinimal ? 2 : 10) };
            var track = new Grid { Height = Height, CornerRadius = new(Ui.IsMinimal ? 2 : 10), Background = Ui.Brush(Ui.P.Raised), Children = { piece } };
            var slider = new Slider { Minimum = 0, StepFrequency = 1, SmallChange = 1, LargeChange = 10, Opacity = .01, Height = Height, IsThumbToolTipEnabled = false };
            var times = Ui.Text("", 15, true);
            var total = Ui.Muted("", 12);
            total.HorizontalAlignment = HorizontalAlignment.Right;
            total.VerticalAlignment = VerticalAlignment.Center;
            var focus = new Border { BorderThickness = new(2), BorderBrush = Ui.Brush("#00000000"), CornerRadius = new(Ui.IsMinimal ? 2 : 11),
                Child = new Grid { Children = { track, slider } } };
            var view = new StackPanel { Spacing = 8, Children = { new Grid { Children = { times, total } }, focus } };
            static string Time(double seconds) => $"{(int)seconds / 60}:{(int)seconds % 60:00}";
            void Draw()
            {
                double width = track.ActualWidth, part = width * Math.Min(1, current.Length / Math.Max(1, current.Duration));
                piece.Width = part;
                piece.Margin = new((width - part) * (current.Max > 0 ? slider.Value / current.Max.Value : 0), 0, 0, 0);
                head.Width = part * Math.Clamp((current.Elapsed ?? 0) / Math.Max(1, current.Length), 0, 1);
            }
            void Send() => window.FormInput(Route, node.Key, new { start = known, held });
            void Release()
            {
                if (!held) return;
                held = false;
                Send();
            }
            track.SizeChanged += (_, _) => Draw();
            slider.ValueChanged += (_, e) =>
            {
                if (e.NewValue == known) return;
                known = e.NewValue;
                Draw();
                Send();
            };
            slider.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler((_, _) => { if (held) return; held = true; Send(); }), true);
            slider.AddHandler(UIElement.PointerReleasedEvent, new PointerEventHandler((_, _) => Release()), true);
            slider.AddHandler(UIElement.PointerCaptureLostEvent, new PointerEventHandler((_, _) => Release()), true);
            slider.GotFocus += (_, _) => { if (slider.FocusState == FocusState.Keyboard) focus.BorderBrush = Ui.Brush(Ui.P.Text); };
            slider.LostFocus += (_, _) => focus.BorderBrush = Ui.Brush("#00000000");
            return new(node.Kind, view, n =>
            {
                current = n;
                slider.Maximum = Math.Max(1, n.Max ?? 0);
                slider.IsEnabled = !n.Disabled;
                AutomationProperties.SetName(slider, n.Label + ", " + n.Shown);
                times.Text = n.Shown ?? "";
                total.Text = n.Elapsed is { } elapsed ? Time(n.Number + elapsed) : Time(n.Length) + " de " + Time(n.Duration);
                if (!held && known != n.Number) { known = n.Number; slider.Value = known; }
                Draw();
            });
        }

        private Part CreateCrop(FormNode node)
        {
            var media = window.pickedMedia;
            bool banner = node.Media == "banner", pending = node.Disabled, playing = banner && WindowsIntegration.AnimationsEnabled;
            var crop = SocialCrop.Centered;
            double width = banner ? 456 : 300, height = banner ? 152 : 300;
            FrameworkElement picture;
            MediaPlayer? player = null;
            BitmapImage? moving = null;
            if (media is { Video: true })
            {
                player = new MediaPlayer { IsMuted = true, IsLoopingEnabled = true, AutoPlay = playing, Source = MediaSource.CreateFromStorageFile(media.File) };
                player.CommandManager.IsEnabled = false;
                var screen = new MediaPlayerElement { Stretch = Stretch.Fill, AreTransportControlsEnabled = false };
                screen.SetMediaPlayer(player);
                player.PlaybackSession.PositionChanged += (session, _) => { if (session.Position.TotalSeconds >= 6) session.Position = TimeSpan.Zero; };
                releases.Add(() => { screen.SetMediaPlayer(null); player.Dispose(); });
                picture = screen;
            }
            else
            {
                var image = new Image { Stretch = Stretch.Fill };
                picture = image;
                if (media is { Animated: true } && banner) _ = LoadMovingAsync(image, media.File);
                else if (media?.Still is { } still) _ = LoadStillAsync(image, still);
            }
            async Task LoadStillAsync(Image image, global::Windows.Graphics.Imaging.SoftwareBitmap still)
            {
                var source = new SoftwareBitmapSource();
                releases.Add(source.Dispose);
                try { await source.SetBitmapAsync(still); image.Source = source; } catch (Exception) { }
            }
            async Task LoadMovingAsync(Image image, StorageFile file)
            {
                try
                {
                    using var stream = await file.OpenReadAsync();
                    moving = new BitmapImage { AutoPlay = playing };
                    await moving.SetSourceAsync(stream);
                    image.Source = moving;
                }
                catch (Exception) { }
            }
            var canvas = new Canvas { Width = width, Height = height, Children = { picture }, Clip = new RectangleGeometry { Rect = new(0, 0, width, height) } };
            var surface = new ContentControl { Content = canvas, IsTabStop = true, UseSystemFocusVisuals = true, HorizontalAlignment = HorizontalAlignment.Center,
                ManipulationMode = ManipulationModes.TranslateX | ManipulationModes.TranslateY | ManipulationModes.Scale };
            canvas.Background = Ui.Brush("#000000");
            if (!banner)
            {
                var guide = new Microsoft.UI.Xaml.Shapes.Ellipse { Width = width, Height = height, Stroke = Ui.Brush("#FFFFFFCC"), StrokeThickness = 2, IsHitTestVisible = false };
                canvas.Children.Add(guide);
            }
            AutomationProperties.SetName(surface, "Área de recorte");
            AutomationProperties.SetHelpText(surface, "Flechas para mover, más y menos para acercar");
            AutomationProperties.SetAutomationId(surface, "friends.form.crop.area");
            var zoom = new Slider { Minimum = 1, Maximum = SocialCrop.MaxZoom, StepFrequency = .01, SmallChange = .1, LargeChange = .25, Value = 1, IsThumbToolTipEnabled = false };
            AutomationProperties.SetName(zoom, "Acercamiento");
            var percent = Ui.Muted("100%", 12);
            percent.MinWidth = 40;
            bool drawing = false;
            void Draw()
            {
                if (media == null) return;
                var box = crop.Place(media.Width, media.Height, width, height);
                (picture.Width, picture.Height) = (box.Width, box.Height);
                Canvas.SetLeft(picture, box.X);
                Canvas.SetTop(picture, box.Y);
                percent.Text = Math.Round(crop.Zoom * 100) + "%";
                drawing = true;
                zoom.Value = crop.Zoom;
                drawing = false;
            }
            void Move(double scale, (double, double)? from = null, (double, double)? to = null)
            {
                if (media == null || pending) return;
                crop = crop.Move(media.Width, media.Height, width, height, scale, from ?? (width / 2, height / 2), to);
                Draw();
            }
            surface.ManipulationDelta += (_, e) =>
            {
                e.Handled = true;
                var (at, by) = (e.Position, e.Delta.Translation);
                Move(crop.Zoom * (e.Delta.Scale > 0 ? e.Delta.Scale : 1), (at.X - by.X, at.Y - by.Y), (at.X, at.Y));
            };
            surface.PointerPressed += (_, _) => surface.Focus(FocusState.Pointer);
            surface.PointerWheelChanged += (_, e) =>
            {
                e.Handled = true;
                var at = e.GetCurrentPoint(surface);
                Move(crop.Zoom * Math.Exp(at.Properties.MouseWheelDelta * .002), (at.Position.X, at.Position.Y));
            };
            surface.KeyDown += (_, e) =>
            {
                double step = Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(global::Windows.System.VirtualKey.Shift)
                    .HasFlag(global::Windows.UI.Core.CoreVirtualKeyStates.Down) ? 24 : 6;
                (double, double)? by = e.Key switch
                {
                    global::Windows.System.VirtualKey.Down => (0, step), global::Windows.System.VirtualKey.Up => (0, -step),
                    global::Windows.System.VirtualKey.Left => (-step, 0), global::Windows.System.VirtualKey.Right => (step, 0), _ => null
                };
                if (by != null) Move(crop.Zoom, (0, 0), by);
                else if (e.Key is global::Windows.System.VirtualKey.Add or (global::Windows.System.VirtualKey)187) Move(crop.Zoom + .1);
                else if (e.Key is global::Windows.System.VirtualKey.Subtract or (global::Windows.System.VirtualKey)189) Move(crop.Zoom - .1);
                else return;
                e.Handled = true;
            };
            zoom.ValueChanged += (_, e) => { if (!drawing) Move(e.NewValue); };
            var tail = new List<FrameworkElement> { percent };
            if (banner && media is { Animated: true })
            {
                Button? toggle = null;
                toggle = Ui.Button("", () =>
                {
                    playing = !playing;
                    if (playing) { player?.Play(); moving?.Play(); } else { player?.Pause(); moving?.Stop(); }
                    Paint();
                });
                void Paint()
                {
                    toggle!.Content = new FontIcon { Glyph = playing ? "\uE769" : "\uE768", FontSize = 14 };
                    AutomationProperties.SetName(toggle, playing ? "Pausar vista previa" : "Reproducir vista previa");
                }
                Paint();
                tail.Add(toggle);
            }
            var hint = Ui.Muted("Arrastra para mover. Usa dos dedos, la rueda o el control para acercar.", 12);
            hint.TextWrapping = TextWrapping.Wrap;
            var reset = Ui.Button("Restablecer", () => { crop = SocialCrop.Centered; Draw(); });
            var save = Ui.PrimaryButton("", () => _ = SaveAsync());
            AutomationProperties.SetAutomationId(save, "friends.form.crop.save");
            save.HorizontalAlignment = HorizontalAlignment.Stretch;
            async Task SaveAsync()
            {
                if (media == null || pending) return;
                pending = true;
                window.FormInput(Route, "@encoding");
                object result;
                try { result = await media.EncodeAsync(crop, () => window.model.MainWindowVisible); }
                catch (SocialMediaException ex) { result = new { error = ex.Message }; }
                window.FormInput(Route, "@encoded", result);
            }
            Draw();
            var frame = Rounded(surface, banner ? 12 : 150);
            frame.HorizontalAlignment = HorizontalAlignment.Center;
            return new(node.Kind, new StackPanel { Spacing = 12, Children = { frame, FriendsLine(zoom, tail.ToArray()), hint, FriendsLine(save, reset) } }, n =>
            {
                pending = n.Disabled;
                save.IsEnabled = reset.IsEnabled = zoom.IsEnabled = !n.Disabled;
                AutomationProperties.SetName(save, n.Label ?? "");
                save.Content = n.Label;
            });
        }
    }
}
