using System.Globalization;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Input;
using Openfy.Core;
using Openfy.Windows.Services;
using VirtualKey = global::Windows.System.VirtualKey;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private StackPanel? transitionsSection;

    private static string FormatCrossfadeDuration(double seconds)
    {
        double clean = MixAnalysis.SanitizeCrossfadeSeconds(seconds);
        return I18n.T("settings.equalizer.transitions.crossfadeSeconds", ("value", clean.ToString("0.#", CultureInfo.InvariantCulture)));
    }

    private void TransitionsSettings()
    {
        var section = transitionsSection = SettingsSection(I18n.T("settings.equalizer.transitions.title"));
        var description = Ui.Muted(I18n.T("settings.equalizer.transitions.description"), 12);
        description.Margin = new(0, 0, 0, 8);
        section.Children.Add(description);

        bool syncing = false;
        var strongTextBrush = Ui.Brush(Ui.P.Text);
        var accentBrush = Ui.Brush(Ui.P.Accent);

        static FrameworkElement TransitionRow(string title, string? detailText, FrameworkElement action, bool bottomBorder)
        {
            var row = new Grid
            {
                Padding = new(0, 17, 0, 17),
                ColumnSpacing = 26,
                RowSpacing = 14,
                BorderBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D)),
                BorderThickness = new(0, 0, 0, bottomBorder ? 1 : 0)
            };
            row.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            row.RowDefinitions.Add(new() { Height = GridLength.Auto });
            row.RowDefinitions.Add(new() { Height = GridLength.Auto });

            var text = new StackPanel { Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
            text.Children.Add(Ui.Text(title, 13, true));
            if (!string.IsNullOrWhiteSpace(detailText))
            {
                var detail = Ui.Muted(detailText, 12);
                detail.LineHeight = 21;
                detail.MaxWidth = 450;
                detail.HorizontalAlignment = HorizontalAlignment.Left;
                text.Children.Add(detail);
            }
            row.Children.Add(text);

            action.VerticalAlignment = VerticalAlignment.Center;
            action.HorizontalAlignment = HorizontalAlignment.Right;
            Grid.SetColumn(action, 1);
            row.Children.Add(action);

            SizeChangedEventHandler resize = (_, args) =>
            {
                bool narrow = args.NewSize.Width < 530;
                Grid.SetColumn(action, narrow ? 0 : 1);
                Grid.SetRow(action, narrow ? 1 : 0);
                Grid.SetColumnSpan(text, narrow ? 2 : 1);
                action.HorizontalAlignment = narrow ? HorizontalAlignment.Left : HorizontalAlignment.Right;
            };
            row.SizeChanged += resize;
            Ui.OnRelease(row, () => row.SizeChanged -= resize);
            return row;
        }

        // 1. Mix mode dropdown
        var transitionModeCombo = new ComboBox { MinWidth = 220 };
        transitionModeCombo.Items.Add(new ComboBoxItem { Tag = "off", Content = I18n.T("settings.equalizer.transitions.off") });
        transitionModeCombo.Items.Add(new ComboBoxItem { Tag = "crossfade", Content = I18n.T("settings.equalizer.transitions.crossfade") });
        transitionModeCombo.Items.Add(new ComboBoxItem { Tag = "automix", Content = I18n.T("settings.equalizer.transitions.automix") });
        if (Ui.IsClay) { transitionModeCombo.CornerRadius = new(14); ClayVisuals.StyleFocus(transitionModeCombo); }
        AutomationProperties.SetName(transitionModeCombo, I18n.T("settings.equalizer.transitions.mode"));
        SelectionChangedEventHandler transitionModeChanged = (_, _) =>
        {
            if (syncing) return;
            if (transitionModeCombo.SelectedItem is not ComboBoxItem { Tag: string chosenMode }) return;
            if (chosenMode == model.TransitionMode) return;
            model.SetTransitionMode(chosenMode);
        };
        transitionModeCombo.SelectionChanged += transitionModeChanged;
        Ui.OnRelease(transitionModeCombo, () => transitionModeCombo.SelectionChanged -= transitionModeChanged);
        section.Children.Add(TransitionRow(I18n.T("settings.equalizer.transitions.mode"), null, transitionModeCombo, bottomBorder: true));

        // 2. Smart duration toggle
        var smartToggle = new ToggleSwitch { IsOn = model.SmartDuration, OffContent = "", OnContent = "", MinWidth = 48 };
        AutomationProperties.SetName(smartToggle, I18n.T("settings.equalizer.transitions.smartDuration"));
        RoutedEventHandler smartToggled = (_, _) =>
        {
            if (syncing) return;
            model.SetSmartDuration(smartToggle.IsOn);
        };
        smartToggle.Toggled += smartToggled;
        Ui.OnRelease(smartToggle, () => smartToggle.Toggled -= smartToggled);
        var smartRow = TransitionRow(
            I18n.T("settings.equalizer.transitions.smartDuration"),
            I18n.T("settings.equalizer.transitions.smartDurationDesc"),
            smartToggle,
            bottomBorder: true);
        section.Children.Add(smartRow);

        // Streaming analysis on metered connections
        var meteredToggle = new ToggleSwitch { IsOn = model.Settings.MixAnalyzeOnMetered, OffContent = "", OnContent = "", MinWidth = 48 };
        AutomationProperties.SetName(meteredToggle, I18n.T("settings.equalizer.transitions.analyzeMetered"));
        RoutedEventHandler meteredToggled = (_, _) => { if (!syncing) model.SetMixAnalyzeOnMetered(meteredToggle.IsOn); };
        meteredToggle.Toggled += meteredToggled;
        Ui.OnRelease(meteredToggle, () => meteredToggle.Toggled -= meteredToggled);
        section.Children.Add(TransitionRow(
            I18n.T("settings.equalizer.transitions.analyzeMetered"),
            I18n.T("settings.equalizer.transitions.analyzeMeteredDesc"),
            meteredToggle,
            bottomBorder: true));

        // 3. Manual duration slider (disabled & dimmed while Smart duration is active or transitions are off)
        var crossfadeTrackRail = new Border
        {
            Height = 3,
            CornerRadius = new(1.5),
            Margin = new(EqThumbRadius, 0, EqThumbRadius, 0),
            Background = Ui.Brush(EqualizerTrackHex()),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Center,
            IsHitTestVisible = false,
            Tag = ClayVisuals.KeepGeometryTag
        };
        var crossfadeFill = new Border
        {
            Height = 3,
            CornerRadius = new(1.5),
            Margin = new(EqThumbRadius, 0, 0, 0),
            Background = accentBrush,
            HorizontalAlignment = HorizontalAlignment.Left,
            VerticalAlignment = VerticalAlignment.Center,
            IsHitTestVisible = false,
            Visibility = Visibility.Collapsed,
            Tag = ClayVisuals.KeepGeometryTag
        };
        var crossfadeSlider = new Slider
        {
            Orientation = Orientation.Horizontal,
            Minimum = MixAnalysis.MinCrossfadeSeconds,
            Maximum = MixAnalysis.MaxCrossfadeSeconds,
            StepFrequency = 0.5,
            SmallChange = 0.5,
            LargeChange = 2.0,
            TickPlacement = TickPlacement.None,
            Width = 220,
            MinHeight = 44,
            VerticalAlignment = VerticalAlignment.Center,
            IsThumbToolTipEnabled = false,
            Template = BuildHorizontalSliderTemplate()
        };
        ApplyEqualizerFocus(crossfadeSlider);
        AutomationProperties.SetName(crossfadeSlider, I18n.T("settings.equalizer.transitions.manualDuration"));

        var crossfadeHost = new Grid { Width = 220, VerticalAlignment = VerticalAlignment.Center };
        crossfadeHost.Children.Add(crossfadeTrackRail);
        crossfadeHost.Children.Add(crossfadeFill);
        crossfadeHost.Children.Add(crossfadeSlider);

        var crossfadeValue = new TextBlock
        {
            FontSize = 13,
            FontFamily = Ui.FontForSize(13),
            FontWeight = FontWeights.SemiBold,
            Foreground = strongTextBrush,
            MinWidth = 76,
            TextAlignment = TextAlignment.Right,
            VerticalAlignment = VerticalAlignment.Center,
            TextWrapping = TextWrapping.NoWrap,
            Tag = "display"
        };
        Typography.SetNumeralAlignment(crossfadeValue, FontNumeralAlignment.Tabular);

        void UpdateCrossfadeVisuals(double seconds)
        {
            double clean = MixAnalysis.SanitizeCrossfadeSeconds(seconds);
            bool transitionsActive = MixAnalysis.SanitizeTransitionMode(model.TransitionMode) != "off";
            bool smart = model.SmartDuration;
            string readout = smart
                ? I18n.T("settings.equalizer.transitions.autoReadout")
                : FormatCrossfadeDuration(clean);
            crossfadeValue.Text = readout;
            string status = transitionsActive
                ? readout
                : readout + ", " + I18n.T("settings.equalizer.transitions.off");
            AutomationProperties.SetItemStatus(crossfadeSlider, status);
            AutomationProperties.SetHelpText(crossfadeSlider, status);

            double trackWidth = crossfadeHost.ActualWidth > 0 ? crossfadeHost.ActualWidth : crossfadeHost.Width;
            double usable = Math.Max(0, trackWidth - EqThumbSize);
            double fraction = Math.Clamp(
                (clean - MixAnalysis.MinCrossfadeSeconds) / (MixAnalysis.MaxCrossfadeSeconds - MixAnalysis.MinCrossfadeSeconds),
                0.0, 1.0);
            double width = fraction * usable;
            crossfadeFill.Width = width;
            crossfadeFill.Visibility = width >= 0.5 ? Visibility.Visible : Visibility.Collapsed;
        }

        void CommitCrossfade(double value)
        {
            if (!crossfadeSlider.IsEnabled) return;
            double snapped = MixAnalysis.SanitizeCrossfadeSeconds(value);
            if (Math.Abs(crossfadeSlider.Value - snapped) > 1e-6)
            {
                bool wasSyncing = syncing;
                syncing = true;
                try { crossfadeSlider.Value = snapped; }
                finally { syncing = wasSyncing; }
            }
            UpdateCrossfadeVisuals(snapped);
            if (Math.Abs(model.CrossfadeSeconds - snapped) < 0.01) return;
            model.SetCrossfadeSeconds(snapped);
        }

        RangeBaseValueChangedEventHandler crossfadeChanged = (_, args) =>
        {
            UpdateCrossfadeVisuals(args.NewValue);
            if (syncing) return;
            CommitCrossfade(args.NewValue);
        };
        KeyEventHandler crossfadeKeyDown = (_, args) =>
        {
            if (!crossfadeSlider.IsEnabled) return;
            if (args.Key == VirtualKey.PageUp)
            {
                args.Handled = true;
                CommitCrossfade(crossfadeSlider.Value + 2.0);
            }
            else if (args.Key == VirtualKey.PageDown)
            {
                args.Handled = true;
                CommitCrossfade(crossfadeSlider.Value - 2.0);
            }
        };
        DoubleTappedEventHandler crossfadeDoubleTapped = (_, args) =>
        {
            if (!crossfadeSlider.IsEnabled) return;
            args.Handled = true;
            CommitCrossfade(MixAnalysis.DefaultCrossfadeSeconds);
        };
        SizeChangedEventHandler crossfadeSized = (_, _) => UpdateCrossfadeVisuals(crossfadeSlider.Value);
        crossfadeSlider.ValueChanged += crossfadeChanged;
        crossfadeSlider.PreviewKeyDown += crossfadeKeyDown;
        crossfadeSlider.AddHandler(UIElement.DoubleTappedEvent, crossfadeDoubleTapped, true);
        crossfadeHost.SizeChanged += crossfadeSized;
        Ui.OnRelease(crossfadeSlider, () =>
        {
            crossfadeSlider.ValueChanged -= crossfadeChanged;
            crossfadeSlider.PreviewKeyDown -= crossfadeKeyDown;
            crossfadeSlider.RemoveHandler(UIElement.DoubleTappedEvent, crossfadeDoubleTapped);
            crossfadeHost.SizeChanged -= crossfadeSized;
        });

        var crossfadeControl = Ui.Row(crossfadeHost, crossfadeValue);
        crossfadeControl.Spacing = 12;
        var crossfadeRow = TransitionRow(I18n.T("settings.equalizer.transitions.manualDuration"), null, crossfadeControl, bottomBorder: false);
        section.Children.Add(crossfadeRow);

        var automixHint = Ui.Muted(I18n.T("settings.equalizer.transitions.automixDesc"), 12);
        automixHint.LineHeight = 20;
        automixHint.Margin = new(0, 0, 0, 12);
        automixHint.Visibility = Visibility.Collapsed;
        section.Children.Add(automixHint);

        bool initialized = false;
        void DimControls(bool active, bool smart, int durationMs, bool requireRich)
        {
            MotionUi.SetOpacity(smartRow, active ? 1f : 0.5f, durationMs, requireRich);
            MotionUi.SetOpacity(crossfadeRow, active && !smart ? 1f : 0.5f, durationMs, requireRich);
        }

        void SyncFromModel()
        {
            var effects = model.AudioEffects;
            syncing = true;
            try
            {
                string transitionMode = MixAnalysis.SanitizeTransitionMode(effects.TransitionMode);
                ComboBoxItem? modeMatch = transitionModeCombo.Items.OfType<ComboBoxItem>().FirstOrDefault(item => item.Tag is string tag && tag == transitionMode);
                if (!ReferenceEquals(transitionModeCombo.SelectedItem, modeMatch))
                    transitionModeCombo.SelectedItem = modeMatch;

                bool transitionsActive = transitionMode != "off";
                bool smartDuration = effects.SmartDuration;
                if (smartToggle.IsOn != smartDuration) smartToggle.IsOn = smartDuration;
                smartToggle.IsEnabled = transitionsActive;
                meteredToggle.IsEnabled = transitionMode == "automix" || transitionsActive && smartDuration;
                AutomationProperties.SetItemStatus(smartToggle, transitionsActive ? "" : I18n.T("settings.equalizer.transitions.off"));

                double fadeSeconds = MixAnalysis.SanitizeCrossfadeSeconds(effects.CrossfadeSeconds);
                if (Math.Abs(crossfadeSlider.Value - fadeSeconds) > 1e-6)
                    crossfadeSlider.Value = fadeSeconds;
                crossfadeSlider.IsEnabled = transitionsActive && !smartDuration;
                UpdateCrossfadeVisuals(fadeSeconds);
                DimControls(transitionsActive, smartDuration, initialized ? 160 : 0, requireRich: true);
                automixHint.Visibility = transitionMode == "automix" ? Visibility.Visible : Visibility.Collapsed;
                initialized = true;
            }
            finally { syncing = false; }
        }

        Action motionChanged = () => DispatcherQueue.TryEnqueue(() =>
        {
            if (released) return;
            DimControls(MixAnalysis.SanitizeTransitionMode(model.TransitionMode) != "off", model.SmartDuration, 0, requireRich: false);
        });

        model.AudioEffectsChanged += SyncFromModel;
        MotionUi.Changed += motionChanged;
        Ui.OnRelease(section, () =>
        {
            model.AudioEffectsChanged -= SyncFromModel;
            MotionUi.Changed -= motionChanged;
            if (ReferenceEquals(transitionsSection, section))
                transitionsSection = null;
        });

        SyncFromModel();
    }
}
