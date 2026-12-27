using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Markup;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;
using Openfy.Core;

namespace Openfy.Windows.Views;
public sealed partial class MainWindow
{
    // One queue view for the window's lifetime: a ListView built per opening was never collected
    // (measured ~0.3 MB and ~2 handles per opening), so the panel is reused instead of rebuilt.
    private Grid? queuePanel;
    private Action? queueRefresh;
    private FrameworkElement QueueView()
    {
        if (queuePanel != null) { queueRefresh?.Invoke(); return queuePanel; }
        var panel = new Grid { RowSpacing = 8 };
        panel.RowDefinitions.Add(new() { Height = GridLength.Auto }); panel.RowDefinitions.Add(new() { Height = new(1, GridUnitType.Star) });
        var count = Ui.Text("", 12); count.Foreground = panelMuted; panel.Children.Add(count);
        var rows = new ListView {
            ItemsSource = model.Upcoming, IsItemClickEnabled = true, CanDragItems = true, CanReorderItems = true, AllowDrop = true,
            SelectionMode = ListViewSelectionMode.Single, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            // The right inset keeps the overlay scrollbar off the rows, so hover and selection boxes are never cut.
            Padding = new(0, 0, 14, 0)
        };
        QueueStates(rows);
        var nextRound = NextRoundFooter(out var nextRoundTitle);
        rows.Footer = nextRound;
        rows.ItemContainerStyle = (Style)XamlReader.Load("""
        <Style xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="ListViewItem"><Setter Property="Padding" Value="8,0,4,0"/><Setter Property="Margin" Value="0,1"/><Setter Property="CornerRadius" Value="8"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="MinHeight" Value="64"/></Style>
        """);
        rows.ItemTemplate = (DataTemplate)XamlReader.Load($$"""
        <DataTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"><Grid Padding="0,8" ColumnSpacing="8"><Grid.ColumnDefinitions><ColumnDefinition Width="16"/><ColumnDefinition Width="44"/><ColumnDefinition Width="*"/><ColumnDefinition Width="30"/><ColumnDefinition Width="30"/></Grid.ColumnDefinitions>
        <TextBlock x:Name="QueueGrip" Text="⠿" Foreground="{{Ui.Xaml(PanelMutedColor)}}" Opacity="0.45" VerticalAlignment="Center" FontSize="20"/>
        {{(Ui.IsClay ? """<Border x:Name="QueueSelectionBar" Width="3" Height="32" CornerRadius="1.5" HorizontalAlignment="Left" VerticalAlignment="Center" Margin="-4,0,0,0" Visibility="Collapsed" IsHitTestVisible="False" AutomationProperties.AccessibilityView="Raw"/>""" : "")}}
        <ContentControl Grid.Column="1" Content="{Binding}" ContentTemplate="{StaticResource TrackCoverTemplate}" IsTabStop="False"/>
        <StackPanel Grid.Column="2" Spacing="4" VerticalAlignment="Center"><TextBlock x:Name="QueueTitle" Text="{Binding Title}" FontSize="13" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="QueueArtist" Text="{Binding Artist}" FontSize="11" Foreground="{{Ui.Xaml(PanelMutedColor)}}" TextTrimming="CharacterEllipsis"/></StackPanel>
        <TextBlock x:Name="QueueLength" Grid.Column="3" Text="{Binding Length}" FontSize="10" Foreground="{{Ui.Xaml(PanelMutedColor)}}" VerticalAlignment="Center"/>
        <Button x:Name="QueueOptions" Grid.Column="4" Content="⋯" Width="30" Height="44" MinWidth="0" Padding="0" Background="Transparent" BorderThickness="0"><Button.Resources><SolidColorBrush x:Key="ButtonBackgroundPointerOver" Color="Transparent"/><SolidColorBrush x:Key="ButtonBackgroundPressed" Color="Transparent"/><SolidColorBrush x:Key="ButtonForegroundPointerOver" Color="#FFFFFF"/><SolidColorBrush x:Key="ButtonForegroundPressed" Color="#FFFFFF"/></Button.Resources></Button>
        </Grid></DataTemplate>
        """);
        void Menu(SongRow row, FrameworkElement anchor) {
            var menu = new MenuFlyout();
            void Add(string label, Action action, bool enabled = true) { var item = new MenuFlyoutItem { Text = label, IsEnabled = enabled }; item.Click += (_, _) => action(); menu.Items.Add(item); }
            int i = model.Upcoming.IndexOf(row);
            Add("Mover arriba", () => model.MoveUpcoming(row.Entry.QueueId!, -1), i > 0);
            Add("Mover abajo", () => model.MoveUpcoming(row.Entry.QueueId!, 1), i < model.Upcoming.Count - 1);
            Add("Quitar de la cola", () => model.RemoveQueue(model.Queue.ToList().FindIndex(item => item.Entry.QueueId == row.Entry.QueueId)));
            menu.ShowAt(anchor);
        }
        rows.ContainerContentChanging += (_, args) => {
            if (args.ItemContainer.ContentTemplateRoot is not Grid template) return;
            if (args.InRecycleQueue) { Ui.ReleaseTree(template); return; }
            if (args.Item is not SongRow song) return;
            if (Ui.Find<ListViewItemPresenter>(args.ItemContainer) is { } presenter)
            {
                presenter.CornerRadius = new(8);
                if (Ui.IsClay) presenter.SelectionIndicatorVisualEnabled = false;
            }
            if (template.FindName("QueueGrip") is TextBlock grip) { grip.Foreground = panelMuted; StyleQueueGrip(args.ItemContainer, grip); }
            if (Ui.IsClay && template.FindName("QueueSelectionBar") is Border bar)
            {
                Ui.ReleaseTree(bar);
                var container = args.ItemContainer;
                void UpdateBar() => bar.Visibility = container.IsSelected ? Visibility.Visible : Visibility.Collapsed;
                bar.Background = queueAccent;
                long token = container.RegisterPropertyChangedCallback(SelectorItem.IsSelectedProperty, (_, _) => UpdateBar());
                Ui.OnRelease(bar, () => container.UnregisterPropertyChangedCallback(SelectorItem.IsSelectedProperty, token));
                UpdateBar();
            }
            if (template.FindName("QueueTitle") is TextBlock title) title.Foreground = frameText;
            if (template.FindName("QueueArtist") is TextBlock artist) artist.Foreground = panelMuted;
            if (template.FindName("QueueLength") is TextBlock length) length.Foreground = panelMuted;
            if (template.FindName("QueueOptions") is Button options) {
                Ui.ReleaseTree(options); AutomationProperties.SetName(options, "Opciones de " + song.Title);
                options.Foreground = panelMuted;
                StateBrushes.Adopt(options, "ButtonBackgroundPointerOver", "ButtonBackgroundPressed", "ButtonForegroundPointerOver", "ButtonForegroundPressed")
                    .Follow(queueHover, "ButtonBackgroundPointerOver")
                    .Follow(queuePressed, "ButtonBackgroundPressed")
                    .Follow(frameWhite, "ButtonForegroundPointerOver", "ButtonForegroundPressed");
                RoutedEventHandler click = (_, _) => Menu(song, options); options.Click += click; Ui.OnRelease(options, () => options.Click -= click);
            }

        };
        rows.ItemClick += (_, args) => { if (args.ClickedItem is SongRow row) _ = model.RunAsync(() => model.JumpAsync(model.Queue.ToList().FindIndex(item => item.Entry.QueueId == row.Entry.QueueId))); };
        string? draggedId = null;
        rows.DragItemsStarting += (_, args) => { draggedId = (args.Items.FirstOrDefault() as SongRow)?.Entry.QueueId; count.Text = "Suelta la canción donde quieras escucharla"; };
        rows.DragItemsCompleted += (_, args) => {
            if (args.DropResult == global::Windows.ApplicationModel.DataTransfer.DataPackageOperation.None) { draggedId = null; Refresh(); return; }
            model.ReorderUpcoming(model.Upcoming.Select(row => row.Entry.QueueId!));
            // Land on the moved row: it stays selected (green tint) so the new position is obvious.
            if (draggedId != null && model.Upcoming.FirstOrDefault(row => row.Entry.QueueId == draggedId) is { } moved) { rows.SelectedItem = moved; rows.ScrollIntoView(moved); AutomationProperties.SetName(rows, "Cola de reproducción: " + moved.Title + " movida a la posición " + (model.Upcoming.IndexOf(moved) + 1)); }
            draggedId = null; Refresh();
        };
        rows.ContextRequested += (_, args) => { var row = (args.OriginalSource as FrameworkElement)?.DataContext as SongRow ?? rows.SelectedItem as SongRow; if (row != null) { Menu(row, rows); args.Handled = true; } };
        rows.KeyDown += (_, args) => {
            bool alt = Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(global::Windows.System.VirtualKey.Menu).HasFlag(global::Windows.UI.Core.CoreVirtualKeyStates.Down);
            if (alt && rows.SelectedItem is SongRow row && args.Key is global::Windows.System.VirtualKey.Up or global::Windows.System.VirtualKey.Down) { model.MoveUpcoming(row.Entry.QueueId!, args.Key == global::Windows.System.VirtualKey.Up ? -1 : 1); args.Handled = true; }
        };
        void Refresh() {
            nextRound.Visibility = model.NextRound.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
            nextRoundTitle.Text = I18n.Tp("player.nextRound", model.NextRound.Count);
            if (draggedId != null) return;
            count.Text = model.Upcoming.Count == 0 && model.NextRound.Count == 0 ? "No hay más canciones en la cola." : model.Upcoming.Count + " canciones pendientes";
        }
        Subscribe(() => model.QueueChanged += Refresh, () => model.QueueChanged -= Refresh);
        Refresh();
        Grid.SetRow(rows, 1); panel.Children.Add(rows);
        queuePanel = panel; queueRefresh = Refresh;
        return panel;
    }

    /// <summary>
    /// Repeat-all preview of the following round, below the pending songs. Read-only rows aligned with the
    /// queue's cover column; the repeater virtualizes against the list's own scroll viewer.
    /// </summary>
    private StackPanel NextRoundFooter(out TextBlock title)
    {
        title = Ui.Text("", 12); title.Foreground = panelMuted; title.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold; title.Margin = new(8, 18, 0, 8);
        var repeater = new ItemsRepeater { ItemsSource = model.NextRound, Layout = new StackLayout { Spacing = 2 }, Margin = new(0, 0, 14, 0) };
        repeater.ItemTemplate = (DataTemplate)XamlReader.Load($$"""
        <DataTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"><Button HorizontalAlignment="Stretch" HorizontalContentAlignment="Stretch" Background="Transparent" BorderThickness="0" CornerRadius="8" MinHeight="64" Padding="32,8,42,8"><Button.Resources><SolidColorBrush x:Key="ButtonBackgroundPointerOver" Color="Transparent"/><SolidColorBrush x:Key="ButtonBackgroundPressed" Color="Transparent"/></Button.Resources><Grid ColumnSpacing="8"><Grid.ColumnDefinitions><ColumnDefinition Width="44"/><ColumnDefinition Width="*"/><ColumnDefinition Width="30"/></Grid.ColumnDefinitions>
        <ContentControl Content="{Binding}" ContentTemplate="{StaticResource TrackCoverTemplate}" IsTabStop="False"/>
        <StackPanel Grid.Column="1" Spacing="4" VerticalAlignment="Center"><TextBlock x:Name="NextTitle" Text="{Binding Title}" FontSize="13" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="NextArtist" Text="{Binding Artist}" FontSize="11" Foreground="{{Ui.Xaml(PanelMutedColor)}}" TextTrimming="CharacterEllipsis"/></StackPanel>
        <TextBlock x:Name="NextLength" Grid.Column="2" Text="{Binding Length}" FontSize="10" Foreground="{{Ui.Xaml(PanelMutedColor)}}" VerticalAlignment="Center"/>
        </Grid></Button></DataTemplate>
        """);
        repeater.ElementPrepared += (sender, args) => {
            if (args.Element is not Button row || row.DataContext is not SongRow song) return;
            Ui.ReleaseTree(row);
            AutomationProperties.SetName(row, "Escuchar " + song.Title);
            if (row.Content is Grid grid) {
                if (grid.FindName("NextTitle") is TextBlock name) name.Foreground = frameText;
                if (grid.FindName("NextArtist") is TextBlock artist) artist.Foreground = panelMuted;
                if (grid.FindName("NextLength") is TextBlock length) length.Foreground = panelMuted;
            }
            StateBrushes.Adopt(row, "ButtonBackgroundPointerOver", "ButtonBackgroundPressed")
                .Follow(queueHover, "ButtonBackgroundPointerOver")
                .Follow(queuePressed, "ButtonBackgroundPressed");
            string? id = song.Entry.QueueId;
            RoutedEventHandler click = (_, _) => { if (id != null) _ = model.RunAsync(() => model.JumpToNextRoundAsync(id)); };
            row.Click += click; Ui.OnRelease(row, () => row.Click -= click);
        };
        repeater.ElementClearing += (_, args) => Ui.ReleaseTree(args.Element);
        var footer = new StackPanel { Visibility = Visibility.Collapsed };
        footer.Children.Add(title); footer.Children.Add(repeater);
        return footer;
    }

    private static void StyleQueueGrip(SelectorItem container, TextBlock grip)
    {
        Ui.ReleaseTree(grip);
        bool over = false, focused = container.FocusState != FocusState.Unfocused;
        void Update() => grip.Opacity = over || focused ? 1 : .45;
        PointerEventHandler entered = (_, _) => { over = true; Update(); };
        PointerEventHandler exited = (_, _) => { over = false; Update(); };
        RoutedEventHandler gotFocus = (_, _) => { focused = true; Update(); };
        RoutedEventHandler lostFocus = (_, _) => { focused = false; Update(); };
        container.PointerEntered += entered;
        container.PointerExited += exited;
        container.PointerCanceled += exited;
        container.GotFocus += gotFocus;
        container.LostFocus += lostFocus;
        Ui.OnRelease(grip, () => {
            container.PointerEntered -= entered;
            container.PointerExited -= exited;
            container.PointerCanceled -= exited;
            container.GotFocus -= gotFocus;
            container.LostFocus -= lostFocus;
        });
        Update();
    }

    /// <summary>
    /// Queue row states: a quiet box on hover, a firmer one while pressed, the brand tint for the selected or
    /// just-moved row, an elevated card while dragging and a green gap where it will land.
    /// </summary>
    private void QueueStates(ListView rows)
    {
        rows.Resources["ListViewItemBackgroundPointerOver"] = queueHover;
        rows.Resources["ListViewItemBackgroundPressed"] = queuePressed;
        rows.Resources["ListViewItemBackgroundSelected"] = queueSelected;
        rows.Resources["ListViewItemBackgroundSelectedPointerOver"] = queueSelectedHover;
        rows.Resources["ListViewItemBackgroundSelectedPressed"] = queueSelectedPressed;
        rows.Resources["ListViewItemSelectionIndicatorBrush"] = queueAccent;
        rows.Resources["ListViewItemSelectionIndicatorPointerOverBrush"] = queueAccent;
        rows.Resources["ListViewItemSelectionIndicatorPressedBrush"] = queueAccent;
        rows.Resources["ListViewItemForegroundSelected"] = frameText;
        rows.Resources["ListViewItemDragBackground"] = queueDragSurface;
        rows.Resources["ListViewItemDragForeground"] = frameText;
        rows.Resources["ListViewItemPlaceholderBackground"] = queueSelected;
        rows.Resources["ListViewItemFocusBorderBrush"] = queueFocus;
        rows.Resources["ListViewItemCornerRadius"] = new CornerRadius(8);
        rows.Resources["ListViewItemSelectionIndicatorCornerRadius"] = new CornerRadius(2);
        rows.Resources["ListViewItemDragThemeOpacity"] = 1d;
    }
}
