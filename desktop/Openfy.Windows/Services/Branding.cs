using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.Graphics.Canvas.Text;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Openfy.Core;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace Openfy.Windows.Services;

public sealed record CustomFontEntry(
    string Id,
    string Family,
    string LegacyFamily,
    string DisplayName,
    string FileName,
    string Format,
    long Size,
    long ImportedAt);

public sealed record ResolvedWindowsLogo(string PngPath, string IcoPath, bool IsCustom, string Variant);

public static partial class Branding
{
    public const int MaxCustomFonts = 10;
    private static readonly Lazy<string[]> installedFamilies = new(() =>
    {
        try
        {
            return CanvasTextFormat.GetSystemFontFamilies()
                .Where(name => !string.IsNullOrWhiteSpace(name) && !name.StartsWith('@'))
                .Distinct(StringComparer.OrdinalIgnoreCase)
                .OrderBy(name => name, StringComparer.OrdinalIgnoreCase)
                .ToArray();
        }
        catch
        {
            return [];
        }
    });

    public static string[] InstalledFamilies() => installedFamilies.Value;

    public static string BrandingDirectory(string stateDirectory) => Path.Combine(stateDirectory, "branding");
    public static string FontsStoreDirectory(string stateDirectory) => Path.Combine(BrandingDirectory(stateDirectory), "fonts");
    public static string FontsIndexPath(string stateDirectory) => Path.Combine(BrandingDirectory(stateDirectory), "fonts.json");
    public static string UserFontsDirectory() => Path.Combine(AppContext.BaseDirectory, "UserFonts");
    public static string LogoDirectory(string stateDirectory) => Path.Combine(BrandingDirectory(stateDirectory), "logo");
    public static string CustomLogoPngPath(string stateDirectory) => Path.Combine(LogoDirectory(stateDirectory), "custom.png");
    public static string CustomLogoIcoPath(string stateDirectory) => Path.Combine(LogoDirectory(stateDirectory), "custom.ico");
    public static string ShortcutIcoPath(string stateDirectory) => Path.Combine(BrandingDirectory(stateDirectory), "shortcut.ico");

    public static IReadOnlyList<CustomFontEntry> LoadCustomFonts(string stateDirectory)
    {
        try
        {
            string index = FontsIndexPath(stateDirectory);
            if (!File.Exists(index)) return [];
            return JsonSerializer.Deserialize<List<CustomFontEntry>>(File.ReadAllText(index), Contracts.Json) ?? [];
        }
        catch
        {
            return [];
        }
    }

    private static void SaveCustomFonts(string stateDirectory, IEnumerable<CustomFontEntry> entries)
    {
        Directory.CreateDirectory(BrandingDirectory(stateDirectory));
        string json = JsonSerializer.Serialize(entries.ToArray(), Contracts.Json);
        string index = FontsIndexPath(stateDirectory);
        string tmp = index + ".tmp";
        File.WriteAllText(tmp, json);
        File.Move(tmp, index, overwrite: true);
    }

    /// <summary>
    /// Ensures all imported fonts in StateDirectory exist under &lt;AppContext.BaseDirectory&gt;\UserFonts
    /// (since app updates replace the binaries folder) and removes leftover deleted fonts.
    /// </summary>
    public static void SyncUserFonts(string stateDirectory)
    {
        try
        {
            var entries = LoadCustomFonts(stateDirectory);
            string userDir = UserFontsDirectory();
            string storeDir = FontsStoreDirectory(stateDirectory);
            var expected = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            if (entries.Count > 0) Directory.CreateDirectory(userDir);
            foreach (var entry in entries)
            {
                string fileName = $"{entry.Id}.{entry.Format}";
                expected.Add(fileName);
                string src = Path.Combine(storeDir, fileName);
                string dest = Path.Combine(userDir, fileName);
                if (!File.Exists(src)) continue;
                var srcInfo = new FileInfo(src);
                if (!File.Exists(dest) || new FileInfo(dest).Length != srcInfo.Length)
                {
                    File.Copy(src, dest, overwrite: true);
                }
            }

            if (Directory.Exists(userDir))
            {
                foreach (string existing in Directory.GetFiles(userDir))
                {
                    if (!expected.Contains(Path.GetFileName(existing)))
                    {
                        try { File.Delete(existing); } catch { /* May still be locked by DirectWrite until restart. */ }
                    }
                }
            }
        }
        catch { /* Startup must never fail on font cache sync. */ }
    }

    public static CustomFontEntry ImportFont(string sourcePath, string stateDirectory)
    {
        var info = new FileInfo(sourcePath);
        if (!info.Exists || info.Length == 0 || info.Length > BrandingCatalog.MaxCustomFontBytes)
            throw new InvalidDataException("El archivo de fuente supera los 20 MB o está vacío.");

        byte[] bytes = File.ReadAllBytes(sourcePath);
        var parsed = FontNameReader.Parse(bytes);
        string id = Convert.ToHexString(SHA256.HashData(bytes))[..16].ToLowerInvariant();
        var current = LoadCustomFonts(stateDirectory).ToList();
        if (current.All(e => e.Id != id) && current.Count >= MaxCustomFonts)
            throw new InvalidOperationException("FONT_LIMIT");

        bool hasDistinctSubfamily = !string.IsNullOrWhiteSpace(parsed.Subfamily)
            && !parsed.Subfamily.Equals("Regular", StringComparison.OrdinalIgnoreCase)
            && !parsed.Subfamily.Equals("Normal", StringComparison.OrdinalIgnoreCase);
        string displayName = hasDistinctSubfamily ? $"{parsed.Family} {parsed.Subfamily}" : parsed.Family;

        string fileName = $"{id}.{parsed.Format}";
        string storeDir = FontsStoreDirectory(stateDirectory);
        string userDir = UserFontsDirectory();
        Directory.CreateDirectory(storeDir);
        Directory.CreateDirectory(userDir);
        File.WriteAllBytes(Path.Combine(storeDir, fileName), bytes);
        File.WriteAllBytes(Path.Combine(userDir, fileName), bytes);

        var entry = new CustomFontEntry(
            id, parsed.Family, parsed.LegacyFamily, displayName,
            Path.GetFileName(sourcePath), parsed.Format, bytes.LongLength,
            DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
        current.RemoveAll(e => e.Id == id);
        current.Add(entry);
        SaveCustomFonts(stateDirectory, current);
        return entry;
    }

    public static void DeleteCustomFont(string id, string stateDirectory)
    {
        var current = LoadCustomFonts(stateDirectory).ToList();
        var removed = current.Where(e => e.Id == id).ToArray();
        if (removed.Length == 0) return;
        current.RemoveAll(e => e.Id == id);
        SaveCustomFonts(stateDirectory, current);
        foreach (var item in removed)
        {
            string file = $"{item.Id}.{item.Format}";
            try { File.Delete(Path.Combine(FontsStoreDirectory(stateDirectory), file)); } catch { }
            try { File.Delete(Path.Combine(UserFontsDirectory(), file)); } catch { }
        }
    }

    public static (bool IsDefault, FontFamily? SingleFont) ResolveFontFamily(string fontChoice, string stateDirectory)
    {
        string normalized = BrandingCatalog.NormalizeWindowsFontChoice(fontChoice);
        if (normalized == BrandingCatalog.DefaultFont) return (true, null);

        if (BrandingCatalog.IsCustomFontChoice(normalized))
        {
            string id = normalized[BrandingCatalog.CustomFontPrefix.Length..];
            var entry = LoadCustomFonts(stateDirectory).FirstOrDefault(e => e.Id == id);
            if (entry != null)
            {
                string userFile = Path.Combine(UserFontsDirectory(), $"{entry.Id}.{entry.Format}");
                if (File.Exists(userFile))
                    return (false, new FontFamily($"ms-appx:///UserFonts/{entry.Id}.{entry.Format}#{entry.Family}"));
            }
            return (true, null);
        }

        if (BrandingCatalog.IsSystemFontChoice(normalized))
        {
            string family = normalized[BrandingCatalog.SystemFontPrefix.Length..];
            return (false, new FontFamily(family));
        }

        var preset = BrandingCatalog.WindowsFontPresets.FirstOrDefault(f => f.Id == normalized);
        if (preset?.Windows is { Length: > 0 } winFamily)
            return (false, new FontFamily(winFamily));

        return (true, null);
    }

    public static bool HasCustomLogo(string stateDirectory) =>
        File.Exists(CustomLogoPngPath(stateDirectory)) && File.Exists(CustomLogoIcoPath(stateDirectory));

    public static async Task ImportLogoAsync(string sourcePath, string stateDirectory)
    {
        var info = new FileInfo(sourcePath);
        if (!info.Exists || info.Length == 0 || info.Length > BrandingCatalog.MaxCustomLogoBytes)
            throw new InvalidDataException("La imagen supera los 5 MB o está vacía.");

        byte[] sourceBytes = await File.ReadAllBytesAsync(sourcePath);
        using var inputStream = new InMemoryRandomAccessStream();
        await inputStream.WriteAsync(CryptographicBuffer.CreateFromByteArray(sourceBytes));
        inputStream.Seek(0);

        var decoder = await BitmapDecoder.CreateAsync(inputStream);
        uint w = decoder.PixelWidth, h = decoder.PixelHeight;
        uint side = Math.Min(w, h);
        if (side == 0) throw new InvalidDataException("La imagen está vacía.");
        uint sx = (w - side) / 2;
        uint sy = (h - side) / 2;

        async Task<byte[]> RenderPngAsync(uint targetSize)
        {
            using var outStream = new InMemoryRandomAccessStream();
            var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId, outStream);
            double scale = (double)targetSize / side;
            var transform = new BitmapTransform
            {
                ScaledWidth = Math.Max(1u, (uint)Math.Round(w * scale)),
                ScaledHeight = Math.Max(1u, (uint)Math.Round(h * scale)),
                InterpolationMode = BitmapInterpolationMode.Fant,
                Bounds = new BitmapBounds
                {
                    X = (uint)Math.Round(sx * scale),
                    Y = (uint)Math.Round(sy * scale),
                    Width = targetSize,
                    Height = targetSize,
                },
            };
            var pixels = await decoder.GetPixelDataAsync(
                BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied, transform,
                ExifOrientationMode.RespectExifOrientation, ColorManagementMode.ColorManageToSRgb);
            encoder.SetPixelData(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied, targetSize, targetSize, 96, 96, pixels.DetachPixelData());
            await encoder.FlushAsync();
            byte[] buf = new byte[outStream.Size];
            outStream.Seek(0);
            using var reader = new DataReader(outStream);
            await reader.LoadAsync((uint)buf.Length);
            reader.ReadBytes(buf);
            return buf;
        }

        byte[] png1024 = await RenderPngAsync(1024);
        var icoFrames = new List<(int Size, byte[] Png)>(IcoWriter.StandardSizes.Length);
        foreach (int sz in IcoWriter.StandardSizes)
            icoFrames.Add((sz, await RenderPngAsync((uint)sz)));
        byte[] icoBytes = IcoWriter.Build(icoFrames);

        string dir = LogoDirectory(stateDirectory);
        Directory.CreateDirectory(dir);
        string pngPath = CustomLogoPngPath(stateDirectory);
        string icoPath = CustomLogoIcoPath(stateDirectory);
        await File.WriteAllBytesAsync(pngPath + ".tmp", png1024);
        File.Move(pngPath + ".tmp", pngPath, overwrite: true);
        await File.WriteAllBytesAsync(icoPath + ".tmp", icoBytes);
        File.Move(icoPath + ".tmp", icoPath, overwrite: true);
    }

    public static void ClearCustomLogo(string stateDirectory)
    {
        try { File.Delete(CustomLogoPngPath(stateDirectory)); } catch { }
        try { File.Delete(CustomLogoIcoPath(stateDirectory)); } catch { }
    }

    public static ResolvedWindowsLogo ResolveLogo(string logoChoice, string themeId, string resolvedMode, string stateDirectory)
    {
        bool hasCustom = HasCustomLogo(stateDirectory);
        var (pngAsset, icoAsset, variant) = BrandingCatalog.ResolveWindowsAssets(logoChoice, themeId, resolvedMode, hasCustom);
        if (variant == BrandingCatalog.CustomLogo)
            return new(CustomLogoPngPath(stateDirectory), CustomLogoIcoPath(stateDirectory), true, variant);

        string assets = Path.Combine(AppContext.BaseDirectory, "Assets");
        return new(Path.Combine(assets, pngAsset), Path.Combine(assets, icoAsset), false, variant);
    }

    private static void SetSvgLogoImage(Image image, string svgText)
    {
        var svg = new Microsoft.UI.Xaml.Media.Imaging.SvgImageSource();
        var stream = new global::Windows.Storage.Streams.InMemoryRandomAccessStream();
        using (var writer = new global::Windows.Storage.Streams.DataWriter(stream.GetOutputStreamAt(0)))
        {
            writer.WriteString(svgText);
            writer.StoreAsync().AsTask().GetAwaiter().GetResult();
            writer.DetachStream();
        }
        stream.Seek(0);
        _ = svg.SetSourceAsync(stream);
        image.Source = svg;
    }

    /// <summary>Loads an image bypassing XAML's URI bitmap cache so replacing custom.png reflects immediately.</summary>
    public static void SetLogoImage(Image image, string path, string? pageTintHex = null)
    {
        string? normalizedTint = BrandingCatalog.ResolvePageTintLogoSeed(
            Openfy.Windows.Views.ThemeStartup.LogoChoice,
            Openfy.Windows.Views.ThemeStartup.Logo.IsCustom,
            pageTintHex);
        if (normalizedTint != null)
        {
            try
            {
                SetSvgLogoImage(image, ThemeColors.ColorLogoSvg(normalizedTint, light: false));
                return;
            }
            catch (Exception error) { SessionLog.Write("branding", "tinted logo failed", error: error); }
        }
        // The colour logo (official «lilac» = «Color») follows the active style's seed inside the app; the .ico/.png
        // files used by the shell stay static. Lila keeps the bundled PNG.
        if (Path.GetFileName(path).StartsWith("Openfy-lilac", StringComparison.OrdinalIgnoreCase)
            && Openfy.Windows.Views.ThemeStartup.Seed is { } seed && seed != Palette.LilacSeed)
        {
            try
            {
                SetSvgLogoImage(image, ThemeColors.ColorLogoSvg(seed, Openfy.Windows.Views.ThemeStartup.Light));
                return;
            }
            catch (Exception error) { SessionLog.Write("branding", "color logo failed", error: error); }
        }
        var bitmap = new BitmapImage { CreateOptions = BitmapCreateOptions.IgnoreImageCache };
        bitmap.UriSource = new Uri(path);
        image.Source = bitmap;
    }

    public static void ApplyShellIcons(ResolvedWindowsLogo resolved, string stateDirectory, bool allowed)
    {
        if (!allowed) return;
        try
        {
            bool isClassic = !resolved.IsCustom && resolved.Variant == "classic";
            string shortcutIco = ShortcutIcoPath(stateDirectory);
            string iconLocation;
            if (isClassic)
            {
                try { if (File.Exists(shortcutIco)) File.Delete(shortcutIco); } catch { }
                iconLocation = Path.Combine(AppContext.BaseDirectory, "Openfy.exe");
            }
            else
            {
                Directory.CreateDirectory(BrandingDirectory(stateDirectory));
                File.Copy(resolved.IcoPath, shortcutIco + ".tmp", overwrite: true);
                File.Move(shortcutIco + ".tmp", shortcutIco, overwrite: true);
                iconLocation = shortcutIco + ",0";
            }

            var candidates = new List<string>();
            string startMenu = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.StartMenu), "Programs", "Openfy.lnk");
            if (File.Exists(startMenu)) candidates.Add(startMenu);
            string desktop = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "Openfy.lnk");
            if (File.Exists(desktop)) candidates.Add(desktop);

            string taskBarPinned = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
                "Microsoft", "Internet Explorer", "Quick Launch", "User Pinned", "TaskBar");
            if (Directory.Exists(taskBarPinned))
                candidates.AddRange(Directory.GetFiles(taskBarPinned, "*.lnk"));

            if (candidates.Count == 0) return;
            var shellType = Type.GetTypeFromProgID("WScript.Shell");
            if (shellType == null) return;
            dynamic shell = Activator.CreateInstance(shellType)!;
            var updated = new List<string>();
            try
            {
                foreach (string lnkPath in candidates)
                {
                    try
                    {
                        dynamic link = shell.CreateShortcut(lnkPath);
                        try
                        {
                            string target = (string?)link.TargetPath ?? "";
                            string args = (string?)link.Arguments ?? "";
                            bool owns = target.EndsWith("\\Openfy.exe", StringComparison.OrdinalIgnoreCase)
                                || (target.EndsWith("\\Openfy.Setup.exe", StringComparison.OrdinalIgnoreCase) && args.Contains("--launch", StringComparison.OrdinalIgnoreCase));
                            if (!owns) continue;
                            if (!string.Equals((string?)link.IconLocation, iconLocation, StringComparison.OrdinalIgnoreCase))
                            {
                                link.IconLocation = iconLocation;
                                link.Save();
                                updated.Add(lnkPath);
                            }
                        }
                        finally { Marshal.FinalReleaseComObject(link); }
                    }
                    catch { /* Best-effort per shortcut. */ }
                }
            }
            finally { Marshal.FinalReleaseComObject(shell); }

            foreach (string path in updated)
                SHChangeNotify(0x00002000 /* SHCNE_UPDATEITEM */, 0x0005 /* SHCNF_PATHW */, path, 0);
            if (updated.Count > 0)
                SHChangeNotify(0x08000000 /* SHCNE_ASSOCCHANGED */, 0x0000, 0, 0);
        }
        catch { /* Shell integration must never crash settings. */ }
    }

    private static class CryptographicBuffer
    {
        public static IBuffer CreateFromByteArray(byte[] data) =>
            global::Windows.Security.Cryptography.CryptographicBuffer.CreateFromByteArray(data);
    }

    [LibraryImport("shell32.dll", StringMarshalling = StringMarshalling.Utf16)]
    private static partial void SHChangeNotify(int eventId, uint flags, string? item1, nint item2);

    [LibraryImport("shell32.dll")]
    private static partial void SHChangeNotify(int eventId, uint flags, nint item1, nint item2);
}
