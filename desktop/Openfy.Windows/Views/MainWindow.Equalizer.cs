using System.Globalization;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Openfy.Core;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;
using VirtualKey = global::Windows.System.VirtualKey;

namespace Openfy.Windows.Views;

public sealed partial class MainWindow
{
    private const double EqPlotHeight = 196;
    private const double EqThumbSize = 16;
    private const double EqThumbRadius = EqThumbSize * 0.5;
    private const double EqStepDb = 0.5;
    private const double EqPageStepDb = 3.0;
    private static readonly string[] EqBandLabels = ["32", "64", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"];
    private static readonly double[] EqAxisDbMarks = [12, 6, 0, -6, -12];

    private StackPanel? equalizerSection;
    private FrameworkElement? equalizerHeading;
    private bool pendingScrollToEqualizer;

    private void OpenEqualizerSettings()
    {
        if (model.Page == "settings" && equalizerHeading is { IsLoaded: true })
        {
            ScrollToEqualizerSection();
            return;
        }
        pendingScrollToEqualizer = true;
        _ = model.RunAsync(SettingsAsync);
    }

    private void ScrollToEqualizerSection()
    {
        if (released || model.Page != "settings" || equalizerHeading == null) return;
        root.UpdateLayout();
        equalizerHeading.StartBringIntoView(new BringIntoViewOptions
        {
            AnimationDesired = MotionUi.BaseMotion,
            VerticalAlignmentRatio = 0.04
        });
    }

    private void EqualizerSettings()
    {
        var section = equalizerSection = SettingsSection(I18n.T("settings.equalizer.title"));
        equalizerHeading = section.Children.FirstOrDefault() as FrameworkElement;

        var description = Ui.Muted(I18n.T("settings.equalizer.description"), 12);
        description.Margin = new(0, 0, 0, 8);
        section.Children.Add(description);

        bool syncing = false;
        bool pendingCurveMorph = false;
        bool dialogOpen = false;
        string lastPresetSignature = "";

        // 1. Master equalizer toggle row
        var eqToggle = new ToggleSwitch { IsOn = model.EqualizerEnabled, OffContent = "", OnContent = "", MinWidth = 48 };
        AutomationProperties.SetName(eqToggle, I18n.T("settings.equalizer.enabled"));
        RoutedEventHandler eqToggled = (_, _) =>
        {
            if (syncing) return;
            model.SetEqualizerEnabled(eqToggle.IsOn);
        };
        eqToggle.Toggled += eqToggled;
        Ui.OnRelease(eqToggle, () => eqToggle.Toggled -= eqToggled);
        section.Children.Add(SettingRow(I18n.T("settings.equalizer.enabled"), I18n.T("settings.equalizer.enabledDesc"), eqToggle));

        // 2. Preset dropdown row (built-in group, custom group, non-selectable "Manual" when edited by hand)
        var comboTextBrush = Ui.Brush(Ui.P.Text);
        var presetCombo = new ComboBox
        {
            MinWidth = 220,
            PlaceholderText = I18n.T("settings.equalizer.manual"),
            PlaceholderForeground = comboTextBrush
        };
        presetCombo.Resources["ComboBoxPlaceHolderForeground"] = comboTextBrush;
        presetCombo.Resources["ComboBoxPlaceHolderForegroundPointerOver"] = comboTextBrush;
        presetCombo.Resources["ComboBoxPlaceHolderForegroundPressed"] = comboTextBrush;
        if (Ui.IsClay) { presetCombo.CornerRadius = new(14); ClayVisuals.StyleFocus(presetCombo); }
        AutomationProperties.SetName(presetCombo, I18n.T("settings.equalizer.preset"));
        SelectionChangedEventHandler presetChanged = (_, _) =>
        {
            if (syncing) return;
            if (presetCombo.SelectedItem is not ComboBoxItem { Tag: string chosenId }) return;
            if (chosenId == model.AudioEffects.Equalizer.PresetId) return;
            pendingCurveMorph = true;
            model.SelectEqualizerPreset(chosenId);
        };
        presetCombo.SelectionChanged += presetChanged;
        Ui.OnRelease(presetCombo, () => presetCombo.SelectionChanged -= presetChanged);
        section.Children.Add(SettingRow(I18n.T("settings.equalizer.preset"), I18n.T("settings.equalizer.presetDesc"), presetCombo));

        // 3 & 4. Band editor + Preamp stay visible and interactive when EQ is off. Only the curve and the fills dim
        // (labels and values keep their full contrast); sliders announce "Desactivado".
        var editorBlock = new StackPanel { Spacing = 0 };
        var curveView = new EqualizerCurveView(EqThumbRadius);
        var gainConverter = new GainValueConverter();

        var bandSliders = new Slider[Equalizer.BandCount];
        var bandFillBars = new Border[Equalizer.BandCount];
        var bandReadouts = new TextBlock[Equalizer.BandCount];
        var bandLabels = new TextBlock[Equalizer.BandCount];
        var bandDragging = new bool[Equalizer.BandCount];
        var bandFocused = new bool[Equalizer.BandCount];

        var mutedBrush = Ui.Brush(Ui.P.TextMuted);
        var strongTextBrush = Ui.Brush(Ui.P.Text);
        var accentBrush = Ui.Brush(Ui.P.Accent);
        var verticalTemplate = BuildVerticalSliderTemplate();

        void UpdateBandIndicator(int index, double db)
        {
            double usableHalf = (EqPlotHeight - EqThumbSize) * 0.5;
            double centerY = EqPlotHeight * 0.5;
            double clamped = Math.Clamp(db, -Equalizer.MaxGainDb, Equalizer.MaxGainDb);
            double magnitude = Math.Abs(clamped) / Equalizer.MaxGainDb * usableHalf;
            var bar = bandFillBars[index];
            bar.Height = magnitude;
            bar.Margin = clamped >= 0
                ? new Thickness(0, centerY - magnitude, 0, 0)
                : new Thickness(0, centerY, 0, 0);
            bar.Visibility = magnitude >= 0.5 ? Visibility.Visible : Visibility.Collapsed;
        }

        void UpdateBandReadout(int index)
        {
            bool active = bandDragging[index] || bandFocused[index];
            double val = bandSliders[index].Value;
            string visualGain = FormatGain(val, asciiMinus: false);
            string srGain = FormatGain(val, asciiMinus: true);
            bandReadouts[index].Text = active ? visualGain : "";
            bandReadouts[index].Opacity = active ? 1.0 : 0.0;
            bandLabels[index].Foreground = active ? strongTextBrush : mutedBrush;
            string status = model.EqualizerEnabled ? srGain : srGain + ", " + I18n.T("settings.equalizer.off");
            AutomationProperties.SetItemStatus(bandSliders[index], status);
            AutomationProperties.SetHelpText(bandSliders[index], status);
        }

        void CommitBand(int index, double value)
        {
            double snapped = SnapStep(value);
            if (Math.Abs(bandSliders[index].Value - snapped) > 1e-6)
            {
                bool wasSyncing = syncing;
                syncing = true;
                try { bandSliders[index].Value = snapped; }
                finally { syncing = wasSyncing; }
            }
            UpdateBandIndicator(index, snapped);
            UpdateBandReadout(index);
            if (Math.Abs(model.AudioEffects.Equalizer.Bands[index] - snapped) < 0.01) return;
            model.SetEqualizerBand(index, snapped);
        }

        var stageInner = new Grid { RowSpacing = 0 };
        stageInner.ColumnDefinitions.Add(new() { Width = new(36) });
        stageInner.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        stageInner.RowDefinitions.Add(new() { Height = new(24) });
        stageInner.RowDefinitions.Add(new() { Height = new(EqPlotHeight) });
        stageInner.RowDefinitions.Add(new() { Height = GridLength.Auto });

        var bandsTitle = Ui.Muted(I18n.T("settings.equalizer.bands"), 11);
        bandsTitle.Tag = "display";
        bandsTitle.FontSize = 11;
        bandsTitle.VerticalAlignment = VerticalAlignment.Center;
        bandsTitle.TextWrapping = TextWrapping.NoWrap;
        Grid.SetColumnSpan(bandsTitle, 2); // the axis column is only 36 px wide; "Bandas" must not wrap into it
        stageInner.Children.Add(bandsTitle);

        var readoutRow = new Grid();
        var slidersGrid = new Grid();
        var labelsRow = new Grid { Margin = new(0, 8, 0, 0) };
        AutomationProperties.SetAccessibilityView(labelsRow, AccessibilityView.Raw);
        for (int i = 0; i < Equalizer.BandCount; i++)
        {
            readoutRow.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            slidersGrid.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
            labelsRow.ColumnDefinitions.Add(new() { Width = new(1, GridUnitType.Star) });
        }
        Grid.SetColumn(readoutRow, 1);
        stageInner.Children.Add(readoutRow);

        // Left dB scale axis (+12, +6, 0, -6, -12) aligned to grid lines and thumb centres
        var axisCanvas = new Canvas { Width = 32, Height = EqPlotHeight, IsHitTestVisible = false };
        AutomationProperties.SetAccessibilityView(axisCanvas, AccessibilityView.Raw);
        foreach (double mark in EqAxisDbMarks)
        {
            string label = mark > 0 ? "+" + ((int)mark).ToString(CultureInfo.InvariantCulture)
                : mark < 0 ? "\u2212" + ((int)Math.Abs(mark)).ToString(CultureInfo.InvariantCulture)
                : "0";
            var tick = new TextBlock
            {
                Text = label,
                FontSize = 10.5,
                LineHeight = 14,
                Width = 30,
                TextAlignment = TextAlignment.Right,
                FontFamily = Ui.FontForSize(10.5),
                FontWeight = mark == 0 ? FontWeights.SemiBold : FontWeights.Normal,
                Foreground = mark == 0 ? strongTextBrush : mutedBrush,
                Tag = "display"
            };
            Typography.SetNumeralAlignment(tick, FontNumeralAlignment.Tabular);
            Canvas.SetTop(tick, curveView.YForDb(mark, EqPlotHeight) - 7.0);
            axisCanvas.Children.Add(tick);
        }
        Grid.SetRow(axisCanvas, 1);
        stageInner.Children.Add(axisCanvas);

        // Plot host: response curve behind the 10 vertical sliders
        var plotHost = new Grid { Height = EqPlotHeight };
        plotHost.Children.Add(curveView.View);
        plotHost.Children.Add(slidersGrid);
        Grid.SetRow(plotHost, 1);
        Grid.SetColumn(plotHost, 1);
        stageInner.Children.Add(plotHost);

        Grid.SetRow(labelsRow, 2);
        Grid.SetColumn(labelsRow, 1);
        stageInner.Children.Add(labelsRow);

        for (int i = 0; i < Equalizer.BandCount; i++)
        {
            int bandIndex = i;
            double hz = Equalizer.Bands[i];
            string freqText = hz >= 1000
                ? I18n.T("settings.equalizer.khz", ("value", (int)(hz / 1000)))
                : I18n.T("settings.equalizer.hz", ("value", (int)hz));
            string bandAria = I18n.T("settings.equalizer.band", ("frequency", freqText));

            var readout = new TextBlock
            {
                FontSize = 11,
                FontFamily = Ui.FontForSize(11),
                FontWeight = FontWeights.SemiBold,
                Foreground = strongTextBrush,
                TextAlignment = TextAlignment.Center,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                TextWrapping = TextWrapping.NoWrap,
                Margin = new(-8, 0, -8, 0),
                Opacity = 0,
                IsHitTestVisible = false,
                Tag = "display"
            };
            Typography.SetNumeralAlignment(readout, FontNumeralAlignment.Tabular);
            AutomationProperties.SetAccessibilityView(readout, AccessibilityView.Raw);
            Grid.SetColumn(readout, i);
            readoutRow.Children.Add(readout);
            bandReadouts[i] = readout;

            var cell = new Grid { HorizontalAlignment = HorizontalAlignment.Stretch, VerticalAlignment = VerticalAlignment.Stretch };
            var trackRail = new Border
            {
                Width = 3,
                CornerRadius = new(1.5),
                Margin = new(0, EqThumbRadius, 0, EqThumbRadius),
                Background = Ui.Brush(EqualizerTrackHex()),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Stretch,
                IsHitTestVisible = false,
                Tag = ClayVisuals.KeepGeometryTag
            };
            var fillBar = new Border
            {
                Width = 3,
                CornerRadius = new(1.5),
                Background = accentBrush,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Top,
                IsHitTestVisible = false,
                Visibility = Visibility.Collapsed,
                Tag = ClayVisuals.KeepGeometryTag
            };
            cell.Children.Add(trackRail);
            cell.Children.Add(fillBar);
            bandFillBars[i] = fillBar;

            var slider = new Slider
            {
                Orientation = Orientation.Vertical,
                Minimum = -Equalizer.MaxGainDb,
                Maximum = Equalizer.MaxGainDb,
                StepFrequency = EqStepDb,
                SmallChange = EqStepDb,
                LargeChange = EqPageStepDb,
                TickPlacement = TickPlacement.None,
                Height = EqPlotHeight,
                HorizontalAlignment = HorizontalAlignment.Stretch,
                VerticalAlignment = VerticalAlignment.Stretch,
                IsThumbToolTipEnabled = false,
                ThumbToolTipValueConverter = gainConverter,
                Template = verticalTemplate
            };
            ApplyEqualizerFocus(slider);
            AutomationProperties.SetName(slider, bandAria);

            RangeBaseValueChangedEventHandler valueChanged = (_, args) =>
            {
                UpdateBandIndicator(bandIndex, args.NewValue);
                UpdateBandReadout(bandIndex);
                if (syncing) return;
                CommitBand(bandIndex, args.NewValue);
            };
            KeyEventHandler previewKeyDown = (_, args) =>
            {
                if (args.Key == VirtualKey.PageUp)
                {
                    args.Handled = true;
                    CommitBand(bandIndex, slider.Value + EqPageStepDb);
                }
                else if (args.Key == VirtualKey.PageDown)
                {
                    args.Handled = true;
                    CommitBand(bandIndex, slider.Value - EqPageStepDb);
                }
            };
            DoubleTappedEventHandler doubleTapped = (_, args) =>
            {
                args.Handled = true;
                CommitBand(bandIndex, 0);
            };
            PointerEventHandler pressed = (_, args) =>
            {
                if (args.Pointer.PointerDeviceType == Microsoft.UI.Input.PointerDeviceType.Mouse
                    && !args.GetCurrentPoint(slider).Properties.IsLeftButtonPressed) return;
                bandDragging[bandIndex] = true;
                UpdateBandReadout(bandIndex);
            };
            PointerEventHandler releasedPointer = (_, _) => { bandDragging[bandIndex] = false; UpdateBandReadout(bandIndex); };
            RoutedEventHandler gotFocus = (_, _) => { bandFocused[bandIndex] = true; UpdateBandReadout(bandIndex); };
            RoutedEventHandler lostFocus = (_, _) => { bandFocused[bandIndex] = false; UpdateBandReadout(bandIndex); };

            slider.ValueChanged += valueChanged;
            slider.PreviewKeyDown += previewKeyDown;
            slider.AddHandler(UIElement.DoubleTappedEvent, doubleTapped, true);
            slider.AddHandler(UIElement.PointerPressedEvent, pressed, true);
            slider.AddHandler(UIElement.PointerReleasedEvent, releasedPointer, true);
            slider.AddHandler(UIElement.PointerCaptureLostEvent, releasedPointer, true);
            slider.AddHandler(UIElement.PointerCanceledEvent, releasedPointer, true);
            slider.GotFocus += gotFocus;
            slider.LostFocus += lostFocus;
            Ui.OnRelease(slider, () =>
            {
                slider.ValueChanged -= valueChanged;
                slider.PreviewKeyDown -= previewKeyDown;
                slider.RemoveHandler(UIElement.DoubleTappedEvent, doubleTapped);
                slider.RemoveHandler(UIElement.PointerPressedEvent, pressed);
                slider.RemoveHandler(UIElement.PointerReleasedEvent, releasedPointer);
                slider.RemoveHandler(UIElement.PointerCaptureLostEvent, releasedPointer);
                slider.RemoveHandler(UIElement.PointerCanceledEvent, releasedPointer);
                slider.GotFocus -= gotFocus;
                slider.LostFocus -= lostFocus;
            });

            cell.Children.Add(slider);
            Grid.SetColumn(cell, i);
            slidersGrid.Children.Add(cell);
            bandSliders[i] = slider;

            var label = new TextBlock
            {
                Text = EqBandLabels[i],
                FontSize = 11,
                FontFamily = Ui.FontForSize(11),
                FontWeight = FontWeights.SemiBold,
                Foreground = mutedBrush,
                HorizontalAlignment = HorizontalAlignment.Center,
                TextAlignment = TextAlignment.Center,
                TextWrapping = TextWrapping.NoWrap,
                Tag = "display"
            };
            Typography.SetNumeralAlignment(label, FontNumeralAlignment.Tabular);
            Grid.SetColumn(label, i);
            labelsRow.Children.Add(label);
            bandLabels[i] = label;
        }

        // Scroll horizontally only on very narrow viewports so every band keeps >= 44 DIP touch width.
        var stageScroll = new ScrollViewer
        {
            Content = stageInner,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
            VerticalScrollBarVisibility = ScrollBarVisibility.Disabled
        };
        SizeChangedEventHandler stageResized = (_, args) =>
            stageInner.Width = Math.Max(480, args.NewSize.Width);
        stageScroll.SizeChanged += stageResized;
        Ui.OnRelease(stageScroll, () => stageScroll.SizeChanged -= stageResized);

        var stageCard = new Border
        {
            Background = Ui.Brush(Ui.P.Surface),
            BorderBrush = Ui.Brush(Ui.IsClay ? Ui.P.GlassBorder : Ui.P.Line),
            BorderThickness = new(1),
            CornerRadius = new(Ui.IsClay ? ClayVisuals.ContainerRadius : 16),
            Padding = Ui.IsClay ? new(0) : new(16, 14, 18, 14),
            Margin = new(0, 16, 0, 4),
            Tag = ClayVisuals.KeepGeometryTag,
            Child = Ui.IsClay
                ? ClayVisuals.WrapWithHighlight(stageScroll, new(ClayVisuals.ContainerRadius), new(18, 16, 20, 16), out _)
                : stageScroll
        };
        FrameworkElement stageElement = Ui.IsClay
            ? ClayVisuals.WrapCardWithShadow(stageCard, (float)ClayVisuals.ContainerRadius, isChrome: false, blurRadius: 18f, offsetY: 6f)
            : stageCard;
        editorBlock.Children.Add(stageElement);

        // 4. Preamp horizontal slider row
        var preampTrackRail = new Border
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
        var preampCenterTick = new Border
        {
            Width = 1.5,
            Height = 10,
            CornerRadius = new(0.75),
            Background = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, Ui.IsClay ? (byte)0x6E : ThemeStartup.Light ? (byte)0x52 : (byte)0x48)),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            IsHitTestVisible = false,
            Tag = ClayVisuals.KeepGeometryTag
        };
        var preampFill = new Border
        {
            Height = 3,
            CornerRadius = new(1.5),
            Background = accentBrush,
            HorizontalAlignment = HorizontalAlignment.Left,
            VerticalAlignment = VerticalAlignment.Center,
            IsHitTestVisible = false,
            Visibility = Visibility.Collapsed,
            Tag = ClayVisuals.KeepGeometryTag
        };
        var preampSlider = new Slider
        {
            Orientation = Orientation.Horizontal,
            Minimum = -Equalizer.MaxPreampDb,
            Maximum = Equalizer.MaxPreampDb,
            StepFrequency = EqStepDb,
            SmallChange = EqStepDb,
            LargeChange = EqPageStepDb,
            TickPlacement = TickPlacement.None,
            Width = 220,
            MinHeight = 44,
            VerticalAlignment = VerticalAlignment.Center,
            IsThumbToolTipEnabled = false,
            ThumbToolTipValueConverter = gainConverter,
            Template = BuildHorizontalSliderTemplate()
        };
        ApplyEqualizerFocus(preampSlider);
        AutomationProperties.SetName(preampSlider, I18n.T("settings.equalizer.preamp"));

        var preampHost = new Grid { Width = 220, VerticalAlignment = VerticalAlignment.Center };
        preampHost.Children.Add(preampTrackRail);
        preampHost.Children.Add(preampCenterTick);
        preampHost.Children.Add(preampFill);
        preampHost.Children.Add(preampSlider);

        var preampValue = new TextBlock
        {
            FontSize = 13,
            FontFamily = Ui.FontForSize(13),
            FontWeight = FontWeights.SemiBold,
            Foreground = strongTextBrush,
            MinWidth = 64,
            TextAlignment = TextAlignment.Right,
            VerticalAlignment = VerticalAlignment.Center,
            TextWrapping = TextWrapping.NoWrap,
            Tag = "display"
        };
        Typography.SetNumeralAlignment(preampValue, FontNumeralAlignment.Tabular);

        void UpdatePreampVisuals(double db)
        {
            string visualGain = FormatGain(db, asciiMinus: false);
            string srGain = FormatGain(db, asciiMinus: true);
            preampValue.Text = visualGain;
            string status = model.EqualizerEnabled ? srGain : srGain + ", " + I18n.T("settings.equalizer.off");
            AutomationProperties.SetItemStatus(preampSlider, status);
            AutomationProperties.SetHelpText(preampSlider, status);

            double trackWidth = preampHost.ActualWidth > 0 ? preampHost.ActualWidth : preampHost.Width;
            double usableHalf = Math.Max(0, (trackWidth - EqThumbSize) * 0.5);
            double centerX = trackWidth * 0.5;
            double clamped = Math.Clamp(db, -Equalizer.MaxPreampDb, Equalizer.MaxPreampDb);
            double magnitude = Math.Abs(clamped) / Equalizer.MaxPreampDb * usableHalf;
            preampFill.Width = magnitude;
            preampFill.Margin = clamped >= 0
                ? new Thickness(centerX, 0, 0, 0)
                : new Thickness(centerX - magnitude, 0, 0, 0);
            preampFill.Visibility = magnitude >= 0.5 ? Visibility.Visible : Visibility.Collapsed;
        }

        void CommitPreamp(double value)
        {
            double snapped = SnapStep(value);
            if (Math.Abs(preampSlider.Value - snapped) > 1e-6)
            {
                bool wasSyncing = syncing;
                syncing = true;
                try { preampSlider.Value = snapped; }
                finally { syncing = wasSyncing; }
            }
            UpdatePreampVisuals(snapped);
            if (Math.Abs(model.AudioEffects.Equalizer.Preamp - snapped) < 0.01) return;
            model.SetEqualizerPreamp(snapped);
        }

        RangeBaseValueChangedEventHandler preampChanged = (_, args) =>
        {
            UpdatePreampVisuals(args.NewValue);
            if (syncing) return;
            CommitPreamp(args.NewValue);
        };
        KeyEventHandler preampKeyDown = (_, args) =>
        {
            if (args.Key == VirtualKey.PageUp)
            {
                args.Handled = true;
                CommitPreamp(preampSlider.Value + EqPageStepDb);
            }
            else if (args.Key == VirtualKey.PageDown)
            {
                args.Handled = true;
                CommitPreamp(preampSlider.Value - EqPageStepDb);
            }
        };
        DoubleTappedEventHandler preampDoubleTapped = (_, args) =>
        {
            args.Handled = true;
            CommitPreamp(0);
        };
        SizeChangedEventHandler preampSized = (_, _) => UpdatePreampVisuals(preampSlider.Value);
        preampSlider.ValueChanged += preampChanged;
        preampSlider.PreviewKeyDown += preampKeyDown;
        preampSlider.AddHandler(UIElement.DoubleTappedEvent, preampDoubleTapped, true);
        preampHost.SizeChanged += preampSized;
        Ui.OnRelease(preampSlider, () =>
        {
            preampSlider.ValueChanged -= preampChanged;
            preampSlider.PreviewKeyDown -= preampKeyDown;
            preampSlider.RemoveHandler(UIElement.DoubleTappedEvent, preampDoubleTapped);
            preampHost.SizeChanged -= preampSized;
        });

        var preampControl = Ui.Row(preampHost, preampValue);
        preampControl.Spacing = 12;
        editorBlock.Children.Add(SettingRow(I18n.T("settings.equalizer.preamp"), I18n.T("settings.equalizer.preampDesc"), preampControl));
        section.Children.Add(editorBlock);

        // 5. Actions row (Reset, Save as preset; Rename & Delete when a custom preset is active)
        var savedStatus = Ui.Muted("", 12);
        savedStatus.Foreground = Ui.Brush(Ui.P.Accent);
        savedStatus.Visibility = Visibility.Collapsed;
        savedStatus.Margin = new(0, 8, 0, 0);
        AutomationProperties.SetLiveSetting(savedStatus, AutomationLiveSetting.Polite);

        var savedTimer = DispatcherQueue.CreateTimer();
        savedTimer.Interval = TimeSpan.FromSeconds(3);
        savedTimer.IsRepeating = false;
        global::Windows.Foundation.TypedEventHandler<Microsoft.UI.Dispatching.DispatcherQueueTimer, object> savedExpired = (_, _) =>
        {
            savedStatus.Visibility = Visibility.Collapsed;
            savedStatus.Text = "";
        };
        savedTimer.Tick += savedExpired;

        void AnnounceSaved()
        {
            savedStatus.Text = I18n.T("settings.equalizer.saved");
            savedStatus.Visibility = Visibility.Visible;
            FrameworkElementAutomationPeer.FromElement(savedStatus)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
            savedTimer.Stop();
            savedTimer.Start();
        }

        CustomPreset? ActiveCustomPreset() =>
            model.AudioEffects.CustomPresets.FirstOrDefault(p => p.Id == model.AudioEffects.Equalizer.PresetId);

        async Task ShowPresetNameDialogAsync(string title, string initialName, Func<string, string?> commit, bool announceSave)
        {
            if (dialogOpen || root.XamlRoot == null) return;
            dialogOpen = true;
            try
            {
                var input = new TextBox
                {
                    Text = initialName,
                    PlaceholderText = I18n.T("settings.equalizer.namePlaceholder"),
                    MaxLength = Equalizer.MaxPresetName
                };
                if (Ui.IsClay) { input.CornerRadius = new(14); ClayVisuals.StyleFocus(input); }
                AutomationProperties.SetName(input, I18n.T("settings.equalizer.nameLabel"));

                var errorText = Ui.Muted("", 12);
                errorText.Foreground = Ui.Brush(Ui.P.Danger);
                errorText.Visibility = Visibility.Collapsed;
                AutomationProperties.SetLiveSetting(errorText, AutomationLiveSetting.Polite);

                var form = new StackPanel { Spacing = 10, MinWidth = 300 };
                form.Children.Add(Ui.Text(I18n.T("settings.equalizer.nameLabel"), 13, true));
                form.Children.Add(input);
                form.Children.Add(errorText);

                var dialog = new ContentDialog
                {
                    XamlRoot = root.XamlRoot,
                    RequestedTheme = ThemeStartup.ElementTheme,
                    Title = title,
                    Content = form,
                    PrimaryButtonText = I18n.T("common.save"),
                    CloseButtonText = I18n.T("common.cancel"),
                    DefaultButton = ContentDialogButton.Primary
                };
                ClayVisuals.StyleDialog(dialog);

                TextChangedEventHandler textChanged = (_, _) =>
                {
                    if (errorText.Visibility == Visibility.Visible)
                    {
                        errorText.Visibility = Visibility.Collapsed;
                        errorText.Text = "";
                    }
                };
                global::Windows.Foundation.TypedEventHandler<ContentDialog, ContentDialogOpenedEventArgs> opened = (_, _) =>
                {
                    input.Focus(FocusState.Programmatic);
                    if (input.Text.Length > 0) input.SelectAll();
                };
                global::Windows.Foundation.TypedEventHandler<ContentDialog, ContentDialogButtonClickEventArgs> primaryClick = (_, args) =>
                {
                    string? error = commit(input.Text);
                    if (error != null)
                    {
                        args.Cancel = true;
                        errorText.Text = error;
                        errorText.Visibility = Visibility.Visible;
                        FrameworkElementAutomationPeer.FromElement(errorText)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
                        input.Focus(FocusState.Programmatic);
                    }
                };

                input.TextChanged += textChanged;
                dialog.Opened += opened;
                dialog.PrimaryButtonClick += primaryClick;
                try
                {
                    if (await dialog.ShowAsync() == ContentDialogResult.Primary && announceSave)
                        AnnounceSaved();
                }
                finally
                {
                    input.TextChanged -= textChanged;
                    dialog.Opened -= opened;
                    dialog.PrimaryButtonClick -= primaryClick;
                }
            }
            finally { dialogOpen = false; }
        }

        Task ShowSaveDialogAsync() => ShowPresetNameDialogAsync(
            I18n.T("settings.equalizer.saveTitle"),
            "",
            name =>
            {
                var (_, error) = model.SaveEqualizerPreset(name);
                return error;
            },
            announceSave: true);

        Task ShowRenameDialogAsync()
        {
            if (ActiveCustomPreset() is not { } custom) return Task.CompletedTask;
            return ShowPresetNameDialogAsync(
                I18n.T("settings.equalizer.renameTitle"),
                custom.Name,
                name => model.RenameEqualizerPreset(custom.Id, name),
                announceSave: false);
        }

        async Task ShowDeleteDialogAsync()
        {
            if (dialogOpen || root.XamlRoot == null || ActiveCustomPreset() is not { } custom) return;
            dialogOpen = true;
            try
            {
                var confirm = new ContentDialog
                {
                    XamlRoot = root.XamlRoot,
                    RequestedTheme = ThemeStartup.ElementTheme,
                    Title = I18n.T("settings.equalizer.deleteTitle", ("name", custom.Name)),
                    Content = Ui.Muted(I18n.T("settings.equalizer.deleteDesc"), 13),
                    PrimaryButtonText = I18n.T("common.delete"),
                    CloseButtonText = I18n.T("common.cancel"),
                    DefaultButton = ContentDialogButton.Close
                };
                ClayVisuals.StyleDialog(confirm);
                if (await confirm.ShowAsync() == ContentDialogResult.Primary)
                    model.DeleteEqualizerPreset(custom.Id);
            }
            finally { dialogOpen = false; }
        }

        // Keep Tag null on every Settings button (VerifyClayAppearance inspects string-tagged Buttons in catalog).
        var resetButton = Ui.Button(I18n.T("settings.equalizer.reset"), () =>
        {
            pendingCurveMorph = true;
            model.ResetEqualizer();
        });
        var saveButton = Ui.Button(I18n.T("settings.equalizer.save"), () => _ = ShowSaveDialogAsync());
        var renameButton = Ui.Button(I18n.T("common.rename"), () => _ = ShowRenameDialogAsync());
        var deleteButton = Ui.Button(I18n.T("common.delete"), () => _ = ShowDeleteDialogAsync());
        var dangerBrush = Ui.Brush(Ui.P.Danger);
        deleteButton.Foreground = dangerBrush;
        if (Ui.IsClay && ThemeStartup.Light)
        {
            // Keep >= 4.5:1 AA contrast for Danger red over light clay button fills in rest, hover, and pressed states.
            deleteButton.Background = Ui.Brush(Ui.P.Surface);
            deleteButton.Resources["ButtonBackgroundPointerOver"] = Ui.Brush(Ui.P.Raised);
            deleteButton.Resources["ButtonForegroundPointerOver"] = dangerBrush;
            deleteButton.Resources["ButtonForegroundPressed"] = Ui.Brush(Ui.P.TextStrong);
        }
        else
        {
            deleteButton.Resources["ButtonForegroundPointerOver"] = dangerBrush;
            deleteButton.Resources["ButtonForegroundPressed"] = dangerBrush;
        }

        var actionsRow = Ui.Wrap(resetButton, saveButton, renameButton, deleteButton);
        var actionsBlock = new StackPanel
        {
            Spacing = 0,
            Padding = new(0, 14, 0, 17),
            BorderBrush = Ui.Brush(ThemePalette.WithAlpha(Ui.P.Overlay, 0x0D)),
            BorderThickness = new(0, 0, 0, 1)
        };
        actionsBlock.Children.Add(actionsRow);
        actionsBlock.Children.Add(savedStatus);
        section.Children.Add(actionsBlock);

        // 6. "Ajustar volumen" toggle row (independent of the EQ switch)
        var normalizeToggle = new ToggleSwitch { IsOn = model.NormalizeVolume, OffContent = "", OnContent = "", MinWidth = 48 };
        AutomationProperties.SetName(normalizeToggle, I18n.T("settings.equalizer.normalize"));
        RoutedEventHandler normToggled = (_, _) =>
        {
            if (syncing) return;
            model.SetNormalize(normalizeToggle.IsOn);
        };
        normalizeToggle.Toggled += normToggled;
        Ui.OnRelease(normalizeToggle, () => normalizeToggle.Toggled -= normToggled);
        section.Children.Add(SettingRow(I18n.T("settings.equalizer.normalize"), I18n.T("settings.equalizer.normalizeDesc"), normalizeToggle));

        void RebuildPresetItems(IReadOnlyList<EqualizerPresetItem> presets)
        {
            presetCombo.Items.Clear();

            var builtInHeader = new ComboBoxItem
            {
                IsEnabled = false,
                IsTabStop = false,
                MinHeight = 28,
                Padding = new(12, 6, 12, 4),
                Content = new TextBlock
                {
                    Text = I18n.T("settings.equalizer.builtIn"),
                    FontSize = 11,
                    FontFamily = Ui.FontForSize(11),
                    FontWeight = FontWeights.SemiBold,
                    Foreground = mutedBrush,
                    Tag = "display"
                }
            };
            AutomationProperties.SetAccessibilityView(builtInHeader, AccessibilityView.Raw);
            presetCombo.Items.Add(builtInHeader);

            var customItems = new List<EqualizerPresetItem>();
            foreach (var preset in presets)
            {
                if (preset.Custom) { customItems.Add(preset); continue; }
                presetCombo.Items.Add(new ComboBoxItem { Tag = preset.Id, Content = PresetDisplayName(preset) });
            }

            if (customItems.Count > 0)
            {
                var customHeader = new ComboBoxItem
                {
                    IsEnabled = false,
                    IsTabStop = false,
                    MinHeight = 32,
                    Margin = new(0, 4, 0, 0),
                    Padding = new(12, 8, 12, 4),
                    BorderBrush = Ui.Brush(Ui.P.Line),
                    BorderThickness = new(0, 1, 0, 0),
                    Content = new TextBlock
                    {
                        Text = I18n.T("settings.equalizer.custom"),
                        FontSize = 11,
                        FontFamily = Ui.FontForSize(11),
                        FontWeight = FontWeights.SemiBold,
                        Foreground = mutedBrush,
                        Tag = "display"
                    }
                };
                AutomationProperties.SetAccessibilityView(customHeader, AccessibilityView.Raw);
                presetCombo.Items.Add(customHeader);

                foreach (var custom in customItems)
                    presetCombo.Items.Add(new ComboBoxItem { Tag = custom.Id, Content = custom.Name });
            }
        }

        bool initialized = false;
        void DimEditor(bool enabled, int durationMs, bool requireRich)
        {
            float opacity = enabled ? 1f : 0.5f;
            MotionUi.SetOpacity(curveView.View, opacity, durationMs, requireRich);
            foreach (var bar in bandFillBars) MotionUi.SetOpacity(bar, opacity, durationMs, requireRich);
            MotionUi.SetOpacity(preampFill, opacity, durationMs, requireRich);
        }
        void SyncFromModel()
        {
            var effects = model.AudioEffects;
            var eq = effects.Equalizer;
            var presets = model.EqualizerPresets;
            bool animateMorph = pendingCurveMorph;
            pendingCurveMorph = false;

            syncing = true;
            try
            {
                if (eqToggle.IsOn != eq.Enabled) eqToggle.IsOn = eq.Enabled;
                if (normalizeToggle.IsOn != effects.Normalize) normalizeToggle.IsOn = effects.Normalize;

                string signature = string.Join('\0', presets.Select(p => (p.Custom ? "1:" : "0:") + p.Id + ":" + p.Name));
                if (signature != lastPresetSignature)
                {
                    lastPresetSignature = signature;
                    RebuildPresetItems(presets);
                }

                if (eq.PresetId == Equalizer.ManualPresetId)
                {
                    presetCombo.SelectedIndex = -1;
                    presetCombo.PlaceholderText = I18n.T("settings.equalizer.manual");
                    AutomationProperties.SetName(presetCombo, $"{I18n.T("settings.equalizer.preset")}, {I18n.T("settings.equalizer.manual")}");
                }
                else
                {
                    ComboBoxItem? match = presetCombo.Items.OfType<ComboBoxItem>().FirstOrDefault(item => item.Tag is string id && id == eq.PresetId);
                    if (!ReferenceEquals(presetCombo.SelectedItem, match))
                        presetCombo.SelectedItem = match;
                    AutomationProperties.SetName(presetCombo, I18n.T("settings.equalizer.preset"));
                }

                for (int i = 0; i < Equalizer.BandCount; i++)
                {
                    double gain = i < eq.Bands.Length ? eq.Bands[i] : 0;
                    if (Math.Abs(bandSliders[i].Value - gain) > 1e-6)
                        bandSliders[i].Value = gain;
                    UpdateBandIndicator(i, gain);
                    UpdateBandReadout(i);
                }

                if (Math.Abs(preampSlider.Value - eq.Preamp) > 1e-6)
                    preampSlider.Value = eq.Preamp;
                UpdatePreampVisuals(eq.Preamp);

                bool isCustomActive = effects.CustomPresets.Any(p => p.Id == eq.PresetId);
                renameButton.Visibility = isCustomActive ? Visibility.Visible : Visibility.Collapsed;
                deleteButton.Visibility = isCustomActive ? Visibility.Visible : Visibility.Collapsed;

                bool alreadyFlat = eq.PresetId == Equalizer.FlatPresetId && Math.Abs(eq.Preamp) < 1e-6 && eq.Bands.All(g => Math.Abs(g) < 1e-6);
                resetButton.IsEnabled = !alreadyFlat;

                DimEditor(eq.Enabled, initialized ? 160 : 0, requireRich: true);
                curveView.SetResponse(eq.Bands, eq.Preamp, animate: animateMorph);
                initialized = true;
            }
            finally { syncing = false; }
        }

        Action motionChanged = () => DispatcherQueue.TryEnqueue(() =>
        {
            if (released) return;
            curveView.OnMotionPreferenceChanged();
            DimEditor(model.EqualizerEnabled, 0, requireRich: false);
        });

        model.AudioEffectsChanged += SyncFromModel;
        MotionUi.Changed += motionChanged;
        Ui.OnRelease(section, () =>
        {
            model.AudioEffectsChanged -= SyncFromModel;
            MotionUi.Changed -= motionChanged;
            savedTimer.Stop();
            savedTimer.Tick -= savedExpired;
            if (ReferenceEquals(equalizerSection, section))
            {
                equalizerSection = null;
                equalizerHeading = null;
            }
        });

        SyncFromModel();

        if (pendingScrollToEqualizer)
        {
            pendingScrollToEqualizer = false;
            DispatcherQueue.TryEnqueue(ScrollToEqualizerSection);
        }
    }

    private static string PresetDisplayName(EqualizerPresetItem item)
    {
        if (item.Custom) return item.Name;
        string key = "settings.equalizer.presets." + item.Id;
        string translated = I18n.T(key);
        return translated == key ? item.Name : translated;
    }

    private static double SnapStep(double value)
    {
        double clamped = Math.Clamp(value, -Equalizer.MaxGainDb, Equalizer.MaxGainDb);
        double snapped = Math.Round(clamped / EqStepDb, MidpointRounding.AwayFromZero) * EqStepDb;
        return Math.Abs(snapped) < 0.01 ? 0.0 : snapped;
    }

    private static string FormatGain(double value, bool asciiMinus)
    {
        if (Math.Abs(value) < 0.05) return I18n.T("settings.equalizer.gain", ("value", "0"));
        string sign = value > 0 ? "+" : (asciiMinus ? "-" : "\u2212");
        string number = Math.Abs(value).ToString("0.#", CultureInfo.InvariantCulture);
        return I18n.T("settings.equalizer.gain", ("value", sign + number));
    }

    private static void ApplyEqualizerFocus(Slider slider)
    {
        slider.FocusVisualMargin = new(0);
        slider.FocusVisualPrimaryBrush = Ui.Brush(Ui.P.Focus);
        slider.FocusVisualSecondaryBrush = Ui.Brush(Ui.P.Bg);
        slider.FocusVisualPrimaryThickness = new(2);
        slider.FocusVisualSecondaryThickness = new(Ui.IsClay || ThemeStartup.Light ? 2 : 1);
    }

    private static string EqualizerTrackHex() => Ui.IsClay
        ? Ui.P.GlassBorder
        : ThemePalette.WithAlpha(Ui.P.Overlay, ThemeStartup.Light ? (byte)0x5C : (byte)0x44);

    private static ControlTemplate BuildVerticalSliderTemplate()
    {
        string accent = Ui.Xaml(Ui.P.Accent);
        string hover = Ui.Xaml(Ui.P.AccentHover);
        string pressed = Ui.Xaml(Ui.P.AccentPressed);
        string surface = Ui.Xaml(Ui.P.Surface);
        return (ControlTemplate)XamlReader.Load($$"""
        <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Slider">
            <Grid x:Name="SliderContainer" Background="Transparent">
                <VisualStateManager.VisualStateGroups>
                    <VisualStateGroup x:Name="CommonStates">
                        <VisualState x:Name="Normal"/>
                        <VisualState x:Name="PointerOver">
                            <Storyboard>
                                <ObjectAnimationUsingKeyFrames Storyboard.TargetName="VerticalThumb" Storyboard.TargetProperty="Background">
                                    <DiscreteObjectKeyFrame KeyTime="0">
                                        <DiscreteObjectKeyFrame.Value>
                                            <SolidColorBrush Color="{{hover}}"/>
                                        </DiscreteObjectKeyFrame.Value>
                                    </DiscreteObjectKeyFrame>
                                </ObjectAnimationUsingKeyFrames>
                            </Storyboard>
                        </VisualState>
                        <VisualState x:Name="Pressed">
                            <Storyboard>
                                <ObjectAnimationUsingKeyFrames Storyboard.TargetName="VerticalThumb" Storyboard.TargetProperty="Background">
                                    <DiscreteObjectKeyFrame KeyTime="0">
                                        <DiscreteObjectKeyFrame.Value>
                                            <SolidColorBrush Color="{{pressed}}"/>
                                        </DiscreteObjectKeyFrame.Value>
                                    </DiscreteObjectKeyFrame>
                                </ObjectAnimationUsingKeyFrames>
                            </Storyboard>
                        </VisualState>
                        <VisualState x:Name="Disabled"/>
                    </VisualStateGroup>
                </VisualStateManager.VisualStateGroups>
                <Grid x:Name="VerticalTemplate" MinWidth="44">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>
                    <Rectangle x:Name="VerticalTrackRect" Grid.RowSpan="3" Width="3" Margin="0,8,0,8" HorizontalAlignment="Center" Fill="Transparent" IsHitTestVisible="False"/>
                    <Rectangle x:Name="VerticalDecreaseRect" Grid.Row="2" Width="3" HorizontalAlignment="Center" Fill="Transparent" IsHitTestVisible="False"/>
                    <Thumb x:Name="VerticalThumb" Grid.Row="1" Width="16" Height="16" HorizontalAlignment="Center" Background="{{accent}}">
                        <Thumb.Template>
                            <ControlTemplate TargetType="Thumb">
                                <Grid Width="16" Height="16" Background="Transparent">
                                    <Ellipse Width="16" Height="16" Fill="{TemplateBinding Background}" Stroke="{{surface}}" StrokeThickness="2"/>
                                </Grid>
                            </ControlTemplate>
                        </Thumb.Template>
                    </Thumb>
                </Grid>
                <Border Width="32" CornerRadius="10" Margin="0,2,0,2" HorizontalAlignment="Center" IsHitTestVisible="False" Control.IsTemplateFocusTarget="True"/>
            </Grid>
        </ControlTemplate>
        """);
    }

    private static ControlTemplate BuildHorizontalSliderTemplate()
    {
        string accent = Ui.Xaml(Ui.P.Accent);
        string hover = Ui.Xaml(Ui.P.AccentHover);
        string pressed = Ui.Xaml(Ui.P.AccentPressed);
        string halo = Ui.Xaml(Ui.P.FrameBackground);
        return (ControlTemplate)XamlReader.Load($$"""
        <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Slider">
            <Grid x:Name="SliderContainer" Background="Transparent">
                <VisualStateManager.VisualStateGroups>
                    <VisualStateGroup x:Name="CommonStates">
                        <VisualState x:Name="Normal"/>
                        <VisualState x:Name="PointerOver">
                            <Storyboard>
                                <ObjectAnimationUsingKeyFrames Storyboard.TargetName="HorizontalThumb" Storyboard.TargetProperty="Background">
                                    <DiscreteObjectKeyFrame KeyTime="0">
                                        <DiscreteObjectKeyFrame.Value>
                                            <SolidColorBrush Color="{{hover}}"/>
                                        </DiscreteObjectKeyFrame.Value>
                                    </DiscreteObjectKeyFrame>
                                </ObjectAnimationUsingKeyFrames>
                            </Storyboard>
                        </VisualState>
                        <VisualState x:Name="Pressed">
                            <Storyboard>
                                <ObjectAnimationUsingKeyFrames Storyboard.TargetName="HorizontalThumb" Storyboard.TargetProperty="Background">
                                    <DiscreteObjectKeyFrame KeyTime="0">
                                        <DiscreteObjectKeyFrame.Value>
                                            <SolidColorBrush Color="{{pressed}}"/>
                                        </DiscreteObjectKeyFrame.Value>
                                    </DiscreteObjectKeyFrame>
                                </ObjectAnimationUsingKeyFrames>
                            </Storyboard>
                        </VisualState>
                        <VisualState x:Name="Disabled"/>
                    </VisualStateGroup>
                </VisualStateManager.VisualStateGroups>
                <Grid x:Name="HorizontalTemplate" MinHeight="44">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="Auto"/>
                        <ColumnDefinition Width="Auto"/>
                        <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>
                    <Rectangle x:Name="HorizontalTrackRect" Grid.ColumnSpan="3" Height="3" Margin="8,0,8,0" VerticalAlignment="Center" Fill="Transparent" IsHitTestVisible="False"/>
                    <Rectangle x:Name="HorizontalDecreaseRect" Grid.Column="0" Height="3" VerticalAlignment="Center" Fill="Transparent" IsHitTestVisible="False"/>
                    <Thumb x:Name="HorizontalThumb" Grid.Column="1" Width="16" Height="16" VerticalAlignment="Center" Background="{{accent}}">
                        <Thumb.Template>
                            <ControlTemplate TargetType="Thumb">
                                <Grid Width="16" Height="16" Background="Transparent">
                                    <Ellipse Width="16" Height="16" Fill="{TemplateBinding Background}" Stroke="{{halo}}" StrokeThickness="2"/>
                                </Grid>
                            </ControlTemplate>
                        </Thumb.Template>
                    </Thumb>
                </Grid>
                <Border Height="28" CornerRadius="10" VerticalAlignment="Center" IsHitTestVisible="False" Control.IsTemplateFocusTarget="True"/>
            </Grid>
        </ControlTemplate>
        """);
    }

    private sealed partial class GainValueConverter : Microsoft.UI.Xaml.Data.IValueConverter
    {
        public object Convert(object value, Type targetType, object parameter, string language)
            => FormatGain(System.Convert.ToDouble(value, CultureInfo.InvariantCulture), asciiMinus: false);

        public object ConvertBack(object value, Type targetType, object parameter, string language)
            => throw new NotSupportedException();
    }
}
