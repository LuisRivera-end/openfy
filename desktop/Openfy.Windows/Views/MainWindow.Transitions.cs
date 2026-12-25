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
        var description = Ui.Muted(I18n.T("settings.equalizer.transitions.description"), 13);
        description.LineHeight = 20;
        description.Margin = new(0, 0, 0, 14);
        catalog.Children.Add(description);

        bool syncing = false;
        var accentBrush = Ui.Brush(Ui.P.Accent);
        var mutedBrush = Ui.Brush(Ui.P.TextMuted);

        // 1. Mix mode card (pill chips matching Android & Web)
        var modeCard = transitionsSection = SettingsSection();
        var (modeRow, updateModeChips) = SettingsChoiceRow(
            I18n.T("settings.equalizer.transitions.mode"),
            null,
            [
                ("off", I18n.T("settings.equalizer.transitions.off"), "off"),
                ("crossfade", I18n.T("settings.equalizer.transitions.crossfade"), "crossfade"),
                ("automix", I18n.T("settings.equalizer.transitions.automix"), "automix"),
            ],
            MixAnalysis.SanitizeTransitionMode(model.TransitionMode),
            chosenMode =>
            {
                if (syncing || chosenMode == model.TransitionMode) return;
                model.SetTransitionMode(chosenMode);
            },
            automationPrefix: "transitions-mode");
        modeCard.Children.Add(modeRow);

        // 2. Smart duration card
        var smartCard = SettingsSection();
        var smartToggle = new ToggleSwitch { IsOn = model.SmartDuration, OffContent = "", OnContent = "", MinWidth = 48 };
        AutomationProperties.SetName(smartToggle, I18n.T("settings.equalizer.transitions.smartDuration"));
        RoutedEventHandler smartToggled = (_, _) =>
        {
            if (syncing) return;
            model.SetSmartDuration(smartToggle.IsOn);
        };
        smartToggle.Toggled += smartToggled;
        Ui.OnRelease(smartToggle, () => smartToggle.Toggled -= smartToggled);
        var smartRow = SettingRow(
            I18n.T("settings.equalizer.transitions.smartDuration"),
            I18n.T("settings.equalizer.transitions.smartDurationDesc"),
            smartToggle);
        smartCard.Children.Add(smartRow);

        // 3. Manual duration card (title + tabular readout, full-width slider, scale labels 2 s / 6 s / 12 s)
        var manualCard = SettingsSection();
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
            HorizontalAlignment = HorizontalAlignment.Stretch,
            MinHeight = 44,
            VerticalAlignment = VerticalAlignment.Center,
            IsThumbToolTipEnabled = false,
            Template = BuildHorizontalSliderTemplate()
        };
        ApplyEqualizerFocus(crossfadeSlider);
        AutomationProperties.SetName(crossfadeSlider, I18n.T("settings.equalizer.transitions.manualDuration"));

        var crossfadeHost = new Grid { HorizontalAlignment = HorizontalAlignment.Stretch, VerticalAlignment = VerticalAlignment.Center };
        crossfadeHost.Children.Add(crossfadeTrackRail);
        crossfadeHost.Children.Add(crossfadeFill);
        crossfadeHost.Children.Add(crossfadeSlider);

        var crossfadeValue = new TextBlock
        {
            FontSize = 13,
            FontFamily = Ui.FontForSize(13),
            FontWeight = FontWeights.SemiBold,
            Foreground = accentBrush,
            TextAlignment = TextAlignment.Right,
            VerticalAlignment = VerticalAlignment.Center,
            TextWrapping = TextWrapping.NoWrap,
            Tag = "display"
        };
        Typography.SetNumeralAlignment(crossfadeValue, FontNumeralAlignment.Tabular);

        var manualHeader = new Grid { ColumnSpacing = 12 };
        manualHeader.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        manualHeader.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        manualHeader.Children.Add(Ui.Text(I18n.T("settings.equalizer.transitions.manualDuration"), 14, true));
        Grid.SetColumn(crossfadeValue, 1);
        manualHeader.Children.Add(crossfadeValue);

        var scaleRow = new Grid();
        scaleRow.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        scaleRow.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        scaleRow.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        var minScale = Ui.Muted(FormatCrossfadeDuration(MixAnalysis.MinCrossfadeSeconds), 11);
        var defaultScale = Ui.Muted(FormatCrossfadeDuration(MixAnalysis.DefaultCrossfadeSeconds), 11);
        defaultScale.HorizontalAlignment = HorizontalAlignment.Center;
        var maxScale = Ui.Muted(FormatCrossfadeDuration(MixAnalysis.MaxCrossfadeSeconds), 11);
        maxScale.HorizontalAlignment = HorizontalAlignment.Right;
        Typography.SetNumeralAlignment(minScale, FontNumeralAlignment.Tabular);
        Typography.SetNumeralAlignment(defaultScale, FontNumeralAlignment.Tabular);
        Typography.SetNumeralAlignment(maxScale, FontNumeralAlignment.Tabular);
        scaleRow.Children.Add(minScale);
        Grid.SetColumn(defaultScale, 1);
        scaleRow.Children.Add(defaultScale);
        Grid.SetColumn(maxScale, 2);
        scaleRow.Children.Add(maxScale);

        var crossfadeRow = new StackPanel { Spacing = 6, Padding = new(0, 4, 0, 4) };
        crossfadeRow.Children.Add(manualHeader);
        crossfadeRow.Children.Add(crossfadeHost);
        crossfadeRow.Children.Add(scaleRow);
        manualCard.Children.Add(crossfadeRow);

        void UpdateCrossfadeVisuals(double seconds)
        {
            double clean = MixAnalysis.SanitizeCrossfadeSeconds(seconds);
            bool transitionsActive = MixAnalysis.SanitizeTransitionMode(model.TransitionMode) != "off";
            bool smart = model.SmartDuration;
            string readout = smart && transitionsActive
                ? I18n.T("settings.equalizer.transitions.autoReadout")
                : FormatCrossfadeDuration(clean);
            crossfadeValue.Text = readout;
            crossfadeValue.Foreground = transitionsActive && !smart ? accentBrush : mutedBrush;
            string status = transitionsActive
                ? readout
                : readout + ", " + I18n.T("settings.equalizer.transitions.off");
            AutomationProperties.SetItemStatus(crossfadeSlider, status);
            AutomationProperties.SetHelpText(crossfadeSlider, status);

            double trackWidth = crossfadeHost.ActualWidth;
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

        // 4. Streaming analysis on metered connections card
        var meteredCard = SettingsSection();
        var meteredToggle = new ToggleSwitch { IsOn = model.Settings.MixAnalyzeOnMetered, OffContent = "", OnContent = "", MinWidth = 48 };
        AutomationProperties.SetName(meteredToggle, I18n.T("settings.equalizer.transitions.analyzeMetered"));
        RoutedEventHandler meteredToggled = (_, _) => { if (!syncing) model.SetMixAnalyzeOnMetered(meteredToggle.IsOn); };
        meteredToggle.Toggled += meteredToggled;
        Ui.OnRelease(meteredToggle, () => meteredToggle.Toggled -= meteredToggled);
        var meteredRow = SettingRow(
            I18n.T("settings.equalizer.transitions.analyzeMetered"),
            I18n.T("settings.equalizer.transitions.analyzeMeteredDesc"),
            meteredToggle);
        meteredCard.Children.Add(meteredRow);

        var automixHint = Ui.Muted(I18n.T("settings.equalizer.transitions.automixDesc"), 12);
        automixHint.LineHeight = 20;
        automixHint.Margin = new(4, 0, 4, 14);
        automixHint.Visibility = Visibility.Collapsed;
        catalog.Children.Add(automixHint);

        bool initialized = false;
        void DimControls(bool active, bool smart, bool meteredEnabled, int durationMs, bool requireRich)
        {
            MotionUi.SetOpacity(smartRow, active ? 1f : 0.5f, durationMs, requireRich);
            MotionUi.SetOpacity(crossfadeRow, active && !smart ? 1f : 0.5f, durationMs, requireRich);
            MotionUi.SetOpacity(meteredRow, meteredEnabled ? 1f : 0.5f, durationMs, requireRich);
        }

        void SyncFromModel()
        {
            var effects = model.AudioEffects;
            syncing = true;
            try
            {
                string transitionMode = MixAnalysis.SanitizeTransitionMode(effects.TransitionMode);
                updateModeChips(transitionMode);

                bool transitionsActive = transitionMode != "off";
                bool smartDuration = effects.SmartDuration;
                bool meteredEnabled = transitionMode == "automix" || (transitionsActive && smartDuration);
                if (smartToggle.IsOn != smartDuration) smartToggle.IsOn = smartDuration;
                smartToggle.IsEnabled = transitionsActive;
                meteredToggle.IsEnabled = meteredEnabled;
                AutomationProperties.SetItemStatus(smartToggle, transitionsActive ? "" : I18n.T("settings.equalizer.transitions.off"));

                double fadeSeconds = MixAnalysis.SanitizeCrossfadeSeconds(effects.CrossfadeSeconds);
                if (Math.Abs(crossfadeSlider.Value - fadeSeconds) > 1e-6)
                    crossfadeSlider.Value = fadeSeconds;
                crossfadeSlider.IsEnabled = transitionsActive && !smartDuration;
                UpdateCrossfadeVisuals(fadeSeconds);
                DimControls(transitionsActive, smartDuration, meteredEnabled, initialized ? 160 : 0, requireRich: true);
                automixHint.Visibility = transitionMode == "automix" ? Visibility.Visible : Visibility.Collapsed;
                initialized = true;
            }
            finally { syncing = false; }
        }

        Action motionChanged = () => DispatcherQueue.TryEnqueue(() =>
        {
            if (released) return;
            string transitionMode = MixAnalysis.SanitizeTransitionMode(model.TransitionMode);
            bool active = transitionMode != "off";
            bool meteredEnabled = transitionMode == "automix" || (active && model.SmartDuration);
            DimControls(active, model.SmartDuration, meteredEnabled, 0, requireRich: false);
        });

        model.AudioEffectsChanged += SyncFromModel;
        MotionUi.Changed += motionChanged;
        Ui.OnRelease(modeCard, () =>
        {
            model.AudioEffectsChanged -= SyncFromModel;
            MotionUi.Changed -= motionChanged;
            if (ReferenceEquals(transitionsSection, modeCard))
                transitionsSection = null;
        });

        SyncFromModel();
    }
}
