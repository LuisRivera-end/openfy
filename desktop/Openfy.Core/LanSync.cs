using System.Globalization;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text.Json;

namespace Openfy.Core;

public sealed record QrPayload(int V, string Id, string Name, string[] Ips, int Port, string Pin, string Code);
public sealed record ManualAddress(string Host, int Port);
public sealed record PortableLocalEntry(string Source, string Hash, string Title, string Artist, string? Album, long? DurationMs);
public sealed record SyncPreferences(bool SyncLibrary, bool SyncTelemetry, long TelemetryConfirmedAt, long PreferencesUpdatedAt);
public sealed record SyncLanInfo(bool Available, string ServiceId, string Name, string[] Ips, int Port);
public sealed record QrMatrix(int Size, string Modules);
public sealed record PairingInfo(string Code, long ExpiresAt, string Payload, QrMatrix Qr, SyncLanInfo Lan);
public sealed record SyncDeviceInfo(
    string Id,
    string Name,
    long CreatedAt,
    long LastSeen,
    bool SyncLibrary,
    bool SyncTelemetry,
    long TelemetryConfirmedAt,
    long PreferencesUpdatedAt);
public sealed record SyncDevicesResponse(SyncDeviceInfo[] Devices);

/// <summary>Pure contract rules and shared wire types for LAN sync without Tailscale.</summary>
public static class LanSync
{
    public const int Version = 1;
    public const string ServiceType = "_openfy._tcp";
    public const int PreferredPort = 37421;
    public const string PairPath = "/api/sync/v1/pair";
    public const string ExchangePath = "/api/sync/v1/exchange";
    public const string EventsPath = "/api/sync/v1/events";
    public const string PairingCodeAlphabet = "23456789ABCDEFGHJKMNPQRSTUVWXYZ";
    public const int PairingCodeLength = 8;
    public const int MaxHeaderBytes = 16 * 1024;
    public const int MaxBodyBytes = 8 * 1024 * 1024;
    public const int MaxPairBodyBytes = 16 * 1024;
    public const int PinByteLength = 32;

    private static readonly HashSet<char> AlphabetSet = new(PairingCodeAlphabet);

    public static string? NormalizeCode(string? input)
    {
        if (string.IsNullOrWhiteSpace(input)) return null;
        Span<char> buffer = stackalloc char[PairingCodeLength];
        int count = 0;
        foreach (char ch in input)
        {
            if (char.IsWhiteSpace(ch) || ch == '-') continue;
            char upper = char.ToUpperInvariant(ch);
            if (!AlphabetSet.Contains(upper) || count >= PairingCodeLength) return null;
            buffer[count++] = upper;
        }
        return count == PairingCodeLength ? new string(buffer) : null;
    }

    public static string? FormatCode(string? input)
    {
        var normalized = NormalizeCode(input);
        return normalized == null ? null : string.Concat(normalized.AsSpan(0, 4), "-", normalized.AsSpan(4, 4));
    }

    public static string ComputePin(ReadOnlySpan<byte> spkiDer)
    {
        Span<byte> hash = stackalloc byte[PinByteLength];
        SHA256.HashData(spkiDer, hash);
        return Convert.ToBase64String(hash);
    }

    public static bool IsValidPin(string? pin)
    {
        if (string.IsNullOrEmpty(pin) || pin.Length != 44) return false;
        Span<byte> decoded = stackalloc byte[PinByteLength];
        return Convert.TryFromBase64String(pin, decoded, out int written) && written == PinByteLength;
    }

    public static bool IsValidIPv4(string? ip)
    {
        if (string.IsNullOrEmpty(ip)) return false;
        var parts = ip.Split('.');
        if (parts.Length != 4) return false;
        foreach (var part in parts)
        {
            if (part.Length is 0 or > 3) return false;
            if (part.Length > 1 && part[0] == '0') return false;
            if (!byte.TryParse(part, NumberStyles.None, CultureInfo.InvariantCulture, out _)) return false;
        }
        return IPAddress.TryParse(ip, out var address) && address.AddressFamily == AddressFamily.InterNetwork;
    }

    public static bool IsPrivateIPv4(IPAddress address)
    {
        if (address.AddressFamily != AddressFamily.InterNetwork) return false;
        var bytes = address.GetAddressBytes();
        return bytes[0] == 10
            || (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31)
            || (bytes[0] == 192 && bytes[1] == 168);
    }

    public static QrPayload? ParseQrPayload(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        try
        {
            using var doc = JsonDocument.Parse(text);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return null;

            if (!root.TryGetProperty("v", out var vProp) || vProp.ValueKind != JsonValueKind.Number || !vProp.TryGetInt32(out int v) || v != Version)
                return null;

            if (!root.TryGetProperty("id", out var idProp) || idProp.ValueKind != JsonValueKind.String)
                return null;
            string? id = idProp.GetString();
            if (string.IsNullOrEmpty(id) || !Guid.TryParseExact(id, "D", out _))
                return null;

            if (!root.TryGetProperty("name", out var nameProp) || nameProp.ValueKind != JsonValueKind.String)
                return null;
            string name = nameProp.GetString()!;

            if (!root.TryGetProperty("ips", out var ipsProp) || ipsProp.ValueKind != JsonValueKind.Array || ipsProp.GetArrayLength() == 0)
                return null;
            var ips = new string[ipsProp.GetArrayLength()];
            int idx = 0;
            foreach (var item in ipsProp.EnumerateArray())
            {
                if (item.ValueKind != JsonValueKind.String) return null;
                string? ip = item.GetString();
                if (!IsValidIPv4(ip)) return null;
                ips[idx++] = ip!;
            }

            if (!root.TryGetProperty("port", out var portProp) || portProp.ValueKind != JsonValueKind.Number || !portProp.TryGetInt32(out int port) || port < 1 || port > 65535)
                return null;

            if (!root.TryGetProperty("pin", out var pinProp) || pinProp.ValueKind != JsonValueKind.String)
                return null;
            string? pin = pinProp.GetString();
            if (!IsValidPin(pin))
                return null;

            if (!root.TryGetProperty("code", out var codeProp) || codeProp.ValueKind != JsonValueKind.String)
                return null;
            if (NormalizeCode(codeProp.GetString()) is not { } normalizedCode)
                return null;

            return new QrPayload(v, id, name, ips, port, pin!, normalizedCode);
        }
        catch (JsonException)
        {
            return null;
        }
    }

    public static ManualAddress? ParseManualAddress(string? input)
    {
        if (string.IsNullOrWhiteSpace(input)) return null;
        string trimmed = input.Trim();
        var parts = trimmed.Split(':');
        if (parts.Length is < 1 or > 2) return null;

        string host = parts[0];
        if (!IsValidIPv4(host)) return null;

        int port = PreferredPort;
        if (parts.Length == 2)
        {
            if (parts[1].Length == 0 || !int.TryParse(parts[1], NumberStyles.None, CultureInfo.InvariantCulture, out port) || port < 1 || port > 65535)
                return null;
        }
        return new ManualAddress(host, port);
    }

    public static string PortableKey(string hash) => "portable:" + hash.Trim().ToLowerInvariant();

    public static PortableLocalEntry ToPortableEntry(string hash, string title, string artist, string? album, long? durationMs)
        => new("portable", hash.Trim().ToLowerInvariant(), title, artist, album, durationMs);

    public static SyncPreferences MergePreferences(SyncPreferences stored, SyncPreferences incoming)
        => incoming.PreferencesUpdatedAt > stored.PreferencesUpdatedAt ? incoming : stored;
}
