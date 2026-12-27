using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32;
using NAudio.CoreAudioApi;
using Openfy.Core;
using Openfy.Windows.Views;
using global::Windows.Networking.Connectivity;

namespace Openfy.Windows.Services;

/// <summary>Technical data and logs for a bug report. Every reading is optional: a failed one is left out.</summary>
internal static class ContactDiagnostics
{
    private const int TextLogChars = 64 * 1024;

    public static List<(string, string)> Technical(bool bug, string displaySize)
    {
        var release = ReleaseInfo.Current;
        var lines = new List<(string, string)> { (Tech("app"), $"{I18n.ReleaseLabel(release.Version)} ({release.Build})"), (Tech("platform"), "Windows") };
        if (!bug) return lines;
        void Add(string key, Func<string?> read)
        {
            try { if (read() is { Length: > 0 } value) lines.Add((Tech(key), value)); }
            catch (Exception error) { SessionLog.Write("contact." + key, "skipped", error: error); }
        }
        Add("system", () => $"{RuntimeInformation.OSDescription} {RuntimeInformation.OSArchitecture}");
        Add("device", () => Bios("SystemManufacturer") + " " + Bios("SystemProductName"));
        Add("processor", () => Registry.GetValue(@"HKEY_LOCAL_MACHINE\HARDWARE\DESCRIPTION\System\CentralProcessor\0", "ProcessorNameString", null) as string);
        Add("memory", () => Gigabytes(GC.GetGCMemoryInfo().TotalAvailableMemoryBytes));
        Add("storage", () => Gigabytes(new DriveInfo(Path.GetPathRoot(ViewModels.MainViewModel.StateDirectory())!).AvailableFreeSpace));
        Add("graphics", Graphics);
        Add("audio", AudioOutput);
        Add("screen", () => displaySize);
        Add("theme", () => $"{ThemeStartup.Theme} · {ThemeStartup.Resolved}");
        Add("language", () => I18n.CurrentLocale);
        Add("network", () => I18n.T("settings.contact.network." + Network()));
        return lines;
    }

    /// <summary>Reads files, so call it off the interface thread.</summary>
    public static List<(string, string)> Logs(string logDirectory)
    {
        var session = SessionLog.DirectoryPath ?? Path.Combine(ViewModels.MainViewModel.StateDirectory(), "session-logs");
        return
        [
            Log("app", Path.Combine(session, "native.jsonl"), ContactReport.MaxLogChars),
            Log("server", Path.Combine(session, "backend.jsonl"), ContactReport.MaxLogChars),
            Log("crash", Path.Combine(logDirectory, "native-error.log"), TextLogChars),
            Log("serverErrors", Path.Combine(logDirectory, "error.log"), TextLogChars),
            Log("previousApp", Path.Combine(session, "native.previous.jsonl"), ContactReport.MaxLogChars),
            Log("previousServer", Path.Combine(session, "backend.previous.jsonl"), ContactReport.MaxLogChars),
        ];
    }

    private static string Tech(string key) => I18n.T("settings.contact.tech." + key);

    private static (string, string) Log(string title, string path, int limit)
    {
        string text = "";
        try
        {
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            // UTF-8 uses up to four bytes per character; never load a whole old log.
            if (stream.Length > limit * 4L) stream.Seek(-limit * 4L, SeekOrigin.End);
            using var reader = new StreamReader(stream, Encoding.UTF8);
            text = Personal(ContactReport.Redact(ContactReport.Tail(reader.ReadToEnd(), limit)));
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { /* A missing log is reported as empty. */ }
        return (I18n.T("settings.contact.logTitles." + title), text);
    }

    private static string Personal(string text)
    {
        foreach (var (name, mark) in new[] { (Environment.MachineName, "<host>"), (Environment.UserName, "<user>") })
            if (name.Length > 2) text = text.Replace(name, mark, StringComparison.OrdinalIgnoreCase);
        return text;
    }

    private static string Gigabytes(long bytes) => $"{bytes / 1073741824d:0.#} GB";
    private static string? Bios(string name) => Registry.GetValue(@"HKEY_LOCAL_MACHINE\HARDWARE\DESCRIPTION\System\BIOS", name, null) as string;

    private static string? Graphics()
    {
        using var adapters = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}");
        var names = new List<string>();
        foreach (var id in adapters?.GetSubKeyNames().Where(name => name.All(char.IsAsciiDigit)) ?? [])
        {
            using var adapter = adapters!.OpenSubKey(id);
            if (adapter?.GetValue("DriverDesc") is string name) names.Add($"{name} ({adapter.GetValue("DriverVersion")})");
        }
        return string.Join("; ", names.Distinct());
    }

    /// <summary>The connection and format, without the device name: it often carries its owner's name.</summary>
    private static string AudioOutput()
    {
        using var devices = new MMDeviceEnumerator();
        using var device = devices.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
        var enumerator = new PropertyKey(new Guid("a45c254e-df1c-4efd-8020-67d146a850e0"), 24);
        var bus = device.Properties.Contains(enumerator) ? device.Properties[enumerator].Value as string : null;
        using var client = device.AudioClient;
        return $"{bus} {client.MixFormat.SampleRate} Hz · {client.MixFormat.Channels}".Trim();
    }

    private static string Network()
    {
        var profile = NetworkInformation.GetInternetConnectionProfile();
        if (profile?.GetNetworkConnectivityLevel() != NetworkConnectivityLevel.InternetAccess) return "offline";
        return profile.IsWlanConnectionProfile ? "wifi" : profile.IsWwanConnectionProfile ? "cellular" : "ethernet";
    }
}
