using System.ComponentModel;
using Microsoft.UI.Xaml;
using Openfy.Windows.ViewModels;
using Windows.Foundation;
using Windows.Media;
using Windows.Storage;
using Windows.Storage.Streams;

namespace Openfy.Windows.Services;

public sealed class MediaControls : IDisposable
{
    private readonly SystemMediaTransportControls controls;
    private readonly MainViewModel model;
    private readonly TypedEventHandler<SystemMediaTransportControls, SystemMediaTransportControlsButtonPressedEventArgs> buttonPressed;
    private readonly TypedEventHandler<SystemMediaTransportControls, PlaybackPositionChangeRequestedEventArgs> positionRequested;
    private readonly PropertyChangedEventHandler propertyChanged;
    private readonly Action artworkChanged;
    private bool disposed;

    public MediaControls(Window window, MainViewModel state)
    {
        model = state;
        controls = SystemMediaTransportControlsInterop.GetForWindow(WindowsIntegration.Handle(window));
        controls.IsEnabled = true; controls.IsPlayEnabled = controls.IsPauseEnabled = controls.IsNextEnabled = controls.IsPreviousEnabled = true;
        buttonPressed = (sender, args) => window.DispatcherQueue.TryEnqueue(() => _ = model.RunAsync(async () => {
            switch (args.Button)
            {
                case SystemMediaTransportControlsButton.Play: if (!model.Playing) await model.ToggleAsync(); break;
                case SystemMediaTransportControlsButton.Pause: if (model.Playing) await model.ToggleAsync(); break;
                case SystemMediaTransportControlsButton.Next: await model.AdvanceAsync(1); break;
                case SystemMediaTransportControlsButton.Previous: await model.AdvanceAsync(-1); break;
            }
        }));
        positionRequested = (sender, args) => window.DispatcherQueue.TryEnqueue(() => _ = model.RunAsync(() => model.SeekAsync(args.RequestedPlaybackPosition.TotalSeconds)));
        propertyChanged = (_, args) => {
            if (args.PropertyName is nameof(model.Title) or nameof(model.Artist) or nameof(model.Playing)) Update();
        };
        artworkChanged = () => _ = UpdateArtworkAsync();
        controls.ButtonPressed += buttonPressed;
        controls.PlaybackPositionChangeRequested += positionRequested;
        model.PropertyChanged += propertyChanged;
        model.ArtworkChanged += artworkChanged;
        if (!string.IsNullOrEmpty(model.Title)) { Update(); _ = UpdateArtworkAsync(); }
    }
    private async Task UpdateArtworkAsync()
    {
        if (disposed) return;
        try {
            var thumb = RandomAccessStreamReference.CreateFromFile(await StorageFile.GetFileFromPathAsync(model.Cover));
            if (disposed) return;
            controls.DisplayUpdater.Thumbnail = thumb; controls.DisplayUpdater.Update();
        } catch { }
    }
    private void Update()
    {
        if (disposed) return;
        controls.PlaybackStatus = model.Playing ? MediaPlaybackStatus.Playing : MediaPlaybackStatus.Paused;
        var updater = controls.DisplayUpdater; updater.Type = MediaPlaybackType.Music;
        updater.MusicProperties.Title = model.Title; updater.MusicProperties.Artist = model.Artist; updater.MusicProperties.AlbumTitle = model.Album; updater.Update();
        controls.UpdateTimelineProperties(new SystemMediaTransportControlsTimelineProperties { StartTime = TimeSpan.Zero, EndTime = TimeSpan.FromSeconds(model.Duration), Position = TimeSpan.FromSeconds(model.Position), MinSeekTime = TimeSpan.Zero, MaxSeekTime = TimeSpan.FromSeconds(model.Duration) });
    }
    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        controls.ButtonPressed -= buttonPressed;
        controls.PlaybackPositionChangeRequested -= positionRequested;
        model.PropertyChanged -= propertyChanged;
        model.ArtworkChanged -= artworkChanged;
        try { controls.IsEnabled = false; } catch { }
    }
}
