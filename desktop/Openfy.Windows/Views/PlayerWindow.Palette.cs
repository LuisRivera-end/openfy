using Openfy.Core;

namespace Openfy.Windows.Views;

public sealed partial class PlayerWindow
{
    /// <summary>
    /// Mini player, widget and fullscreen draw over the artwork background in every theme, so their controls keep
    /// fixed colours (today's look) instead of the Personalización palette.
    /// </summary>
    private static ThemePalette Fixed => ThemePalette.Classic;
}
