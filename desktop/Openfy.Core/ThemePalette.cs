namespace Openfy.Core;

/// <summary>
/// Semantic colours of the native frame and controls. Values use the views' "#RRGGBB" or "#RRGGBBAA"
/// convention (alpha last, as <c>Ui.Brush</c> parses them). Colours that come from artwork or from the
/// album/artist tint contracts are not part of the palette.
/// </summary>
public sealed record ThemePalette(
    string Bg, string Surface, string SurfaceAlt, string Raised, string RaisedAlt,
    string Text, string TextStrong, string TextMuted, string TextSubtle,
    string Accent, string AccentHover, string AccentPressed, string OnAccent, string Focus,
    string Line, string Overlay, string Scrim, string Glass, string GlassSolid,
    string FrameBackground, string FrameSurface, string FrameMuted, string FrameEdge,
    string SidebarGlass, string PlayerGlass, string PanelMuted,
    string TextSoft, string TextBody, string TextSecondary, string TextMeta, string TextFaint,
    string ChipSelected, string OnChipSelected, string Tile, string ArtworkFallback, string Skeleton, string DragSurface,
    string FocusSoft, string AccentSoft, string StatusOffline, string AvatarFill, string AvatarInk,
    string OnText, string GlassBorder, string Danger)
{
    /// <summary>Today's look: dark surfaces and the Openfy green.</summary>
    public static ThemePalette Classic { get; } = new(
        Bg: "#09090B", Surface: "#151518", SurfaceAlt: "#18181B", Raised: "#202024", RaisedAlt: "#1C1C1F",
        Text: "#F4F4F5", TextStrong: "#FFFFFF", TextMuted: "#A1A1AA", TextSubtle: "#9999A2",
        Accent: "#1ED760", AccentHover: "#4AE37F", AccentPressed: "#19BD54", OnAccent: "#07160B", Focus: "#6DED9A",
        Line: "#FFFFFF12", Overlay: "#FFFFFF", Scrim: "#000000", Glass: "#202024D9", GlassSolid: "#202024",
        FrameBackground: "#101012", FrameSurface: "#202024", FrameMuted: "#A1A1AA", FrameEdge: "#FFFFFF0B",
        SidebarGlass: "#151517", PlayerGlass: "#18181C", PanelMuted: "#C9C9D2",
        TextSoft: "#E4E4E7", TextBody: "#DCDCE2", TextSecondary: "#B5B5BF", TextMeta: "#8F8F99", TextFaint: "#757581",
        ChipSelected: "#E9E9EA", OnChipSelected: "#131315", Tile: "#26262B", ArtworkFallback: "#25252A", Skeleton: "#29292F", DragSurface: "#2C2C33",
        FocusSoft: "#8AE9AA", AccentSoft: "#5BDA87", StatusOffline: "#777777", AvatarFill: "#383442", AvatarInk: "#D5CCE9",
        OnText: "#07160B", GlassBorder: "#FFFFFF12", Danger: "#FFA3A3");

    public static ThemePalette Current { get; set; } = Classic;

    /// <summary>Returns <paramref name="color"/> ("#RRGGBB" or "#RRGGBBAA") with its alpha replaced.</summary>
    public static string WithAlpha(string color, byte alpha) => $"#{color.TrimStart('#')[..6]}{alpha:X2}";
}
