using System.Globalization;
using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Openfy.Core;
using Openfy.Windows.ViewModels;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private sealed record SidebarIdentity(string? Owner, string? Name, string? Handle, string? Bio,
        string? Visibility, string? Color, string? Avatar, string? Banner, bool Connected, YouTubeSong? Anthem, int AnthemStart,
        Dictionary<string, string>? Theme);

    private SidebarIdentity? sidebarIdentity;
    private BitmapImage? profilePhoto, profileCover;
    private Dictionary<string, string>? profileCoverTheme;
    private ProfileBrushes? cardBrushes;
    private Button? profileButton;
    private Flyout? profileCard;
    private Action? paintProfileShortcut, paintProfileCard;
    private string? profileShortcut;
    private bool confirmingSignOut;

    private void SetProfileIdentity(SidebarIdentity? value)
    {
        if (value == null || !SocialContract.Id(value.Owner) || string.IsNullOrWhiteSpace(value.Name) ||
            string.IsNullOrWhiteSpace(value.Handle)) value = null;
        var previous = sidebarIdentity;
        if (previous?.Anthem?.VideoId != value?.Anthem?.VideoId || previous?.AnthemStart != value?.AnthemStart) EndProfileAudio("card");
        if (previous?.Owner != value?.Owner || value == null) profileCard?.Hide();
        if (previous?.Owner != value?.Owner || previous?.Avatar != value?.Avatar) profilePhoto = null;
        if (previous?.Owner != value?.Owner || previous?.Banner != value?.Banner) {
            profileCover = null;
            profileCoverTheme = null;
        }
        sidebarIdentity = value;
        paintProfileShortcut?.Invoke();
        paintProfileCard?.Invoke();
    }

    private async Task ReceivePortraitAsync(JsonElement message)
    {
        var owner = message.GetProperty("owner").GetString();
        var kind = message.GetProperty("kind").GetString();
        var id = message.GetProperty("id").GetString();
        bool Current() => !released && sidebarIdentity is { } me && owner == me.Owner && id != null &&
            (kind == "avatar" && id == me.Avatar || kind == "banner" && id == me.Banner);
        if (!Current() || message.GetProperty("jpeg").GetString() is not { Length: > 0 and <= 1_500_000 } jpeg) return;
        using var bytes = new MemoryStream(Convert.FromBase64String(jpeg));
        using var stream = bytes.AsRandomAccessStream();
        var image = new BitmapImage { DecodePixelWidth = kind == "avatar" ? 160 : 640 };
        await image.SetSourceAsync(stream);
        if (!Current()) return;
        if (kind == "avatar") profilePhoto = image;
        else {
            profileCover = image;
            var pixels = await BannerSampleAsync(stream);
            if (!Current()) return;
            PostSocial(new { action = "cardPalette", owner, id, pixels });
        }
        paintProfileShortcut?.Invoke();
        paintProfileCard?.Invoke();
    }

    private static TextBlock ProfileLine(double size, bool bold = false)
    {
        var line = Ui.Text("", size, bold);
        line.TextWrapping = TextWrapping.NoWrap;
        line.TextTrimming = TextTrimming.CharacterEllipsis;
        return line;
    }

    private Grid ProfileAvatar(int size, out Action paint, ProfileBrushes? colors = null, bool presence = true)
    {
        var avatar = new Grid { Width = size, Height = size };
        var initial = Ui.Text("", size * .45, true);
        initial.HorizontalAlignment = HorizontalAlignment.Center;
        initial.VerticalAlignment = VerticalAlignment.Center;
        var photo = new Image { Stretch = Stretch.UniformToFill };
        var face = new Grid { CornerRadius = new(size / 2), Children = { initial, photo } };
        avatar.Children.Add(face);
        var dot = new Border { Width = size > 40 ? 17 : 12, Height = size > 40 ? 17 : 12,
            BorderThickness = new(size > 40 ? 3 : 2), CornerRadius = new(10),
            HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom };
        avatar.Children.Add(dot);
        paint = () => {
            var me = sidebarIdentity;
            initial.Text = me?.Name is { Length: > 0 } name ? StringInfo.GetNextTextElement(name).ToUpperInvariant() : "♪";
            initial.Foreground = colors?.OnAccent ?? Ui.Brush(Ui.P.OnAccent);
            face.Background = colors?.Accent ?? Ui.Brush(Ui.P.Accent);
            photo.Source = profilePhoto;
            dot.Visibility = !presence || me == null ? Visibility.Collapsed : Visibility.Visible;
            dot.BorderBrush = colors?.Top ?? Ui.Brush(Ui.P.Surface);
            dot.Background = Ui.Brush(me?.Connected == true && model.InternetAvailable ? "#31C77B" : Ui.P.StatusOffline);
        };
        return avatar;
    }

    private Button ProfileShortcut()
    {
        var button = profileButton = Ui.Button("Mi perfil", ShowProfileCard);
        AutomationProperties.SetAutomationId(button, "profile.shortcut");
        button.HorizontalAlignment = button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        button.Padding = new(10, 8, 12, 8);
        button.BorderThickness = new(0);
        var avatar = ProfileAvatar(36, out var paintAvatar);
        var name = ProfileLine(14, true);
        var handle = ProfileLine(12);
        var lines = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Children = { name, handle } };
        var chevron = Ui.Icon("down", 17);
        chevron.RenderTransformOrigin = new(.5, .5);
        chevron.RenderTransform = new RotateTransform { Angle = 180 };
        var row = new Grid { ColumnSpacing = 10 };
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        Grid.SetColumn(lines, 1);
        Grid.SetColumn(chevron, 2);
        row.Children.Add(avatar);
        row.Children.Add(lines);
        row.Children.Add(chevron);
        button.Content = row;
        paintProfileShortcut = () => {
            var me = sidebarIdentity;
            name.Text = me?.Name ?? (model.SocialSigned ? "Mi perfil" : "Iniciar sesión");
            handle.Text = me == null ? (model.SocialSigned ? "Abrir Amigos" : "Openfy Social") :
                !model.InternetAvailable || !me.Connected ? "Sin conexión" : "@" + me.Handle;
            name.Foreground = frameText;
            handle.Foreground = frameMuted;
            paintAvatar();
            Ui.Tint(chevron, frameMuted);
            chevron.Visibility = me == null ? Visibility.Collapsed : Visibility.Visible;
            button.CornerRadius = new(Ui.IsMinimal ? 0 : 12);
            button.Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0E));
            string label = me == null ? name.Text : $"Mi perfil, {name.Text}, @{me.Handle}";
            AutomationProperties.SetName(button, label);
            ToolTipService.SetToolTip(button, label);
        };
        Appearance.SetStyle(button, paintProfileShortcut);
        System.ComponentModel.PropertyChangedEventHandler changed = (_, args) => {
            if (args.PropertyName == nameof(model.InternetAvailable)) { paintProfileShortcut?.Invoke(); paintProfileCard?.Invoke(); }
        };
        model.PropertyChanged += changed;
        Ui.OnRelease(button, () => { model.PropertyChanged -= changed; profileCard?.Hide(); paintProfileShortcut = null; });
        return button;
    }

    private const string SignOutRed = "#E5484D";

    private Button? DialogButton(string name)
    {
        static Button? Find(DependencyObject parent, string name)
        {
            if (parent is Button button && button.Name == name) return button;
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(parent); i++)
                if (Find(VisualTreeHelper.GetChild(parent, i), name) is { } found) return found;
            return null;
        }
        return VisualTreeHelper.GetOpenPopupsForXamlRoot(root.XamlRoot)
            .Select(popup => popup.Child == null ? null : Find(popup.Child, name)).FirstOrDefault(found => found != null);
    }

    private async Task ConfirmSignOutAsync()
    {
        if (confirmingSignOut || released || (sidebarIdentity?.Owner ?? friendsView?.Owner) is not { } owner) return;
        confirmingSignOut = true;
        try
        {
            profileCard?.Hide();
            // Keep this text in step with social/client/SignOutDialog.vue.
            var dialog = new ContentDialog
            {
                XamlRoot = root.XamlRoot, RequestedTheme = ThemeStartup.ElementTheme,
                Title = "¿Cerrar sesión?",
                Content = "Tu música y tus descargas seguirán en este dispositivo. Para volver a usar tu cuenta tendrás que iniciar sesión.",
                // Without a default, WinUI focuses the first button without applying the accent to it.
                PrimaryButtonText = "Cancelar", SecondaryButtonText = "Cerrar sesión",
                DefaultButton = ContentDialogButton.None,
                SecondaryButtonStyle = (Style)Application.Current.Resources["AccentButtonStyle"]
            };
            foreach (var (state, fill) in new[] { ("", "#C9353B"), ("PointerOver", "#D6454B"), ("Pressed", "#B02C32") })
            {
                dialog.Resources["AccentButtonBackground" + state] = Ui.Brush(fill);
                dialog.Resources["AccentButtonBorderBrush" + state] = Ui.Brush(fill);
                dialog.Resources["AccentButtonForeground" + state] = Ui.Brush("#FFFFFF");
            }
            ClayVisuals.StyleDialog(dialog);
            if (await dialog.ShowAsync() == ContentDialogResult.Secondary && !released && (sidebarIdentity?.Owner ?? friendsView?.Owner) == owner)
                PostSocial(new { v = 1, action = "signout", owner });
        }
        catch (Exception) { /* Another open dialog or a closing window leaves the session untouched. */ }
        finally { confirmingSignOut = false; }
        if (!released) profileButton?.Focus(FocusState.Programmatic);
    }

    private void ShowProfileCard()
    {
        if (profileButton == null || profileCard != null || released) return;
        if (sidebarIdentity == null) { OpenFriends(shortcut: "mine"); return; }
        var colors = cardBrushes = new ProfileBrushes();
        var surface = colors.Top;
        var style = new Style(typeof(FlyoutPresenter));
        style.Setters.Add(new Setter(Control.PaddingProperty, new Thickness(0)));
        style.Setters.Add(new Setter(Control.BackgroundProperty, surface));
        style.Setters.Add(new Setter(Control.BorderBrushProperty, colors.Hairline));
        style.Setters.Add(new Setter(Control.BorderThicknessProperty, new Thickness(1)));
        style.Setters.Add(new Setter(Control.CornerRadiusProperty, new CornerRadius(Ui.IsMinimal ? 0 : 16)));
        var flyout = profileCard = new Flyout { Placement = FlyoutPlacementMode.TopEdgeAlignedLeft, FlyoutPresenterStyle = style };
        var panel = new StackPanel { Width = 300, Background = colors.Wash, RequestedTheme = root.ActualTheme };
        var cover = new Image { Stretch = Stretch.UniformToFill };
        var banner = new Grid { Height = 100, Children = { cover } };
        panel.Children.Add(banner);
        var head = new Grid { Margin = new(16, -34, 16, 0) };
        var avatar = ProfileAvatar(64, out var paintAvatar, colors);
        avatar.Margin = new(4);
        head.Children.Add(new Grid { HorizontalAlignment = HorizontalAlignment.Left,
            Children = { new Border { Background = surface, CornerRadius = new(36) }, avatar } });
        var audience = Ui.Muted("", 12);
        audience.Foreground = colors.Muted;
        var audienceIcon = new FontIcon { FontSize = 13, Foreground = audience.Foreground };
        var badge = Ui.Row(audienceIcon, audience);
        badge.Spacing = 6;
        badge.HorizontalAlignment = HorizontalAlignment.Right;
        badge.VerticalAlignment = VerticalAlignment.Bottom;
        badge.Margin = new(0, 0, 3, 9);
        head.Children.Add(badge);
        panel.Children.Add(head);
        var name = ProfileLine(22, true);
        var handle = ProfileLine(13);
        name.Foreground = colors.Text;
        handle.Foreground = colors.Muted;
        var bio = Ui.Text("", 13);
        bio.Foreground = colors.Text;
        bio.MaxLines = 2;
        bio.TextTrimming = TextTrimming.CharacterEllipsis;
        bio.Margin = new(0, 8, 0, 0);
        panel.Children.Add(new StackPanel { Margin = new(20, 5, 20, 14), Children = { name, handle, bio } });
        var songName = ProfileLine(13, true);
        var artist = ProfileLine(12);
        songName.Foreground = colors.Text;
        artist.Foreground = colors.Muted;
        var songText = new StackPanel { Children = { songName, artist } };
        var play = Ui.Icon("play", 16);
        Ui.Tint(play, colors.Text);
        var songRow = new Grid { ColumnSpacing = 12 };
        songRow.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        songRow.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        Grid.SetColumn(songText, 1);
        var thumbnail = new Image { Width = 38, Height = 38, Stretch = Stretch.UniformToFill };
        var placeholder = new FontIcon { Glyph = "\uE8D6", FontSize = 18, Foreground = colors.Muted };
        var sleeve = new Border {
            CornerRadius = new(6), Background = colors.Top,
            Child = new Grid { Width = 38, Height = 38, Children = { placeholder, thumbnail } }
        };
        var stop = new FontIcon { Glyph = "\uE71A", FontSize = 15, Foreground = colors.Text };
        songRow.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        Grid.SetColumn(play, 2);
        Grid.SetColumn(stop, 2);
        songRow.Children.Add(sleeve);
        songRow.Children.Add(play);
        songRow.Children.Add(stop);
        songRow.Children.Add(songText);
        var anthem = Ui.Button("Reproducir canción de perfil", () => {
            if (sidebarIdentity?.Anthem is not { } song || !SocialContract.Valid(song)) return;
            if (profileAudioKey == "card") EndProfileAudio("card");
            else _ = model.RunAsync(() => ListenToProfileAsync("card", song.VideoId, sidebarIdentity.AnthemStart));
        }, palette: Ui.P);
        AutomationProperties.SetAutomationId(anthem, "profile.anthem");
        anthem.HorizontalAlignment = anthem.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        anthem.CornerRadius = new(Ui.IsMinimal ? 0 : 12);
        anthem.Margin = new(16, 0, 16, 12);
        anthem.Padding = new(14, 7, 12, 7);
        colors.Style(anthem);
        anthem.BorderBrush = colors.Hairline;
        anthem.BorderThickness = new(1);
        anthem.Content = songRow;
        panel.Children.Add(anthem);
        var actions = new StackPanel { Margin = new(8, 0, 8, 8) };
        void Add(string title, string target, string glyph)
        {
            var item = Ui.Button(title, () => OpenFriends(shortcut: target), palette: Ui.P);
            item.MinHeight = 40;
            colors.Style(item, flat: true);
            item.CornerRadius = new(Ui.IsMinimal ? 0 : 9);
            item.Padding = new(12, 0, 12, 0);
            item.HorizontalAlignment = item.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            var icon = new FontIcon { Glyph = glyph, FontSize = 16, Foreground = colors.Muted };
            var arrow = ProfileIcon("forward", 15, colors.Muted);
            arrow.HorizontalAlignment = HorizontalAlignment.Right;
            var label = Ui.Text(title, 14);
            label.Foreground = colors.Text;
            var line = Ui.Row(icon, label);
            line.Spacing = 12;
            item.Content = new Grid { Children = { line, arrow } };
            AutomationProperties.SetAutomationId(item, "profile." + target);
            actions.Children.Add(item);
        }
        Add("Ver mi perfil", "mine", "\uE77B");
        Add("Privacidad", "privacy", "\uE72E");
        Add("Cuenta y sesiones", "account", "\uE772");
        actions.Margin = new(8, 0, 8, 10);
        panel.Children.Add(actions);
        var danger = colors.Danger;
        var leave = Ui.Button("Cerrar sesión", () => _ = ConfirmSignOutAsync(), palette: Ui.P);
        AutomationProperties.SetAutomationId(leave, "profile.signout");
        var leaveLabel = Ui.Text("Cerrar sesión", 13, true);
        leaveLabel.Foreground = danger;
        leave.Content = Ui.Row(new FontIcon { Glyph = "\uF3B1", FontSize = 14, Foreground = danger }, leaveLabel);
        leave.Foreground = danger;
        leave.Background = Ui.Brush(SignOutRed + "24");
        leave.BorderBrush = Ui.Brush(SignOutRed);
        leave.Resources["ButtonBorderBrushPointerOver"] = leave.Resources["ButtonBorderBrushPressed"] = leave.BorderBrush;
        leave.Resources["ButtonForegroundPointerOver"] = leave.Resources["ButtonForegroundPressed"] = danger;
        leave.Resources["ButtonBackgroundPointerOver"] = Ui.Brush(SignOutRed + "40");
        leave.Resources["ButtonBackgroundPressed"] = Ui.Brush(SignOutRed + "58");
        leave.BorderThickness = new(1);
        leave.Margin = new(16, 0, 16, 16);
        leave.HorizontalAlignment = HorizontalAlignment.Stretch;
        leave.MinHeight = 36;
        leave.Padding = new(10, 6, 10, 6);
        panel.Children.Add(leave);
        paintProfileCard = () => {
            if (sidebarIdentity is not { } me) return;
            if ((profileCoverTheme ?? me.Theme) is { } theme) {
                colors.Apply(theme);
                panel.RequestedTheme = theme["colorScheme"] == "light" ? ElementTheme.Light : ElementTheme.Dark;
            }
            paintAvatar();
            cover.Source = profileCover;
            banner.Background = Ui.Gradient(Palette.NormalizeSeed(me.Color) ?? Ui.P.Accent, me.Theme?["--of-top"] ?? Ui.P.Raised);
            name.Text = me.Name;
            handle.Text = "@" + me.Handle;
            audienceIcon.Glyph = me.Visibility == "public" ? "\uE774" : "\uE72E";
            audience.Text = me.Visibility == "public" ? "Perfil público" : "Perfil privado";
            anthem.Visibility = SocialContract.Valid(me.Anthem) ? Visibility.Visible : Visibility.Collapsed;
            var art = ProfileArt(me.Anthem);
            if ((thumbnail.Source as BitmapImage)?.UriSource != art)
                thumbnail.Source = art == null ? null : new BitmapImage(art) { DecodePixelWidth = 90 };
            stop.Visibility = profileAudioKey == "card" ? Visibility.Visible : Visibility.Collapsed;
            play.Visibility = profileAudioKey == "card" ? Visibility.Collapsed : Visibility.Visible;
            songName.Text = me.Anthem?.Title ?? "";
            artist.Text = string.Join(", ", me.Anthem?.Artists ?? []);
            AutomationProperties.SetName(anthem, profileAudioKey == "card" ? "Detener fragmento" : $"Reproducir canción de perfil: {songName.Text} · {artist.Text}");
            bio.Text = me.Bio ?? "";
            bio.Visibility = string.IsNullOrWhiteSpace(me.Bio) ? Visibility.Collapsed : Visibility.Visible;
        };
        paintProfileCard();
        flyout.Content = new ScrollViewer { Content = panel, MaxHeight = Math.Max(160, root.ActualHeight - 40),
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        flyout.Closed += (_, _) => {
            paintProfileCard = null;
            cardBrushes = null;
            EndProfileAudio("card");
            profileCard = null;
            Ui.ReleaseTree(panel, permanent: true);
            PostSocial(new { v = 1, action = "card", expanded = false });
        };
        flyout.ShowAt(profileButton);
        PostSocial(new { v = 1, action = "card", expanded = true });
    }
}
