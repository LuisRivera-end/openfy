using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Input;
using Openfy.Windows.ViewModels;

namespace Openfy.Windows.Views;

public static partial class Ui
{
    internal const int VideoIntentMs = 180;

    internal static void PrepareVideoOnIntent(FrameworkElement element, MainViewModel model, Func<string?> target)
    {
        var timer = element.DispatcherQueue.CreateTimer();
        timer.IsRepeating = false;
        timer.Interval = TimeSpan.FromMilliseconds(VideoIntentMs);
        bool pointer = false, focus = false;
        void Update()
        {
            if (pointer || focus) timer.Start();
            else timer.Stop();
        }
        timer.Tick += (_, _) =>
        {
            if (element.IsLoaded && (pointer || focus) && target() is { } id) _ = model.PrepareVideoAsync(id);
        };
        PointerEventHandler enter = (_, _) => { pointer = true; Update(); };
        PointerEventHandler leave = (_, _) => { pointer = false; Update(); };
        RoutedEventHandler got = (_, _) => { focus = true; Update(); };
        RoutedEventHandler lost = (_, _) => { focus = false; Update(); };
        element.PointerEntered += enter;
        element.PointerExited += leave;
        element.PointerCanceled += leave;
        element.GotFocus += got;
        element.LostFocus += lost;
        OnRelease(element, () =>
        {
            timer.Stop();
            element.PointerEntered -= enter;
            element.PointerExited -= leave;
            element.PointerCanceled -= leave;
            element.GotFocus -= got;
            element.LostFocus -= lost;
        });
    }
}
