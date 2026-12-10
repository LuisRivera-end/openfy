using System.Text.Json;
using Openfy.Core;
using Xunit;

public sealed class LanSyncTests
{
    private static JsonElement LoadFixture()
        => JsonSerializer.Deserialize<JsonElement>(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "lan-sync-contract.json")));

    [Fact]
    public void MatchesContractConstantsAndPaths()
    {
        var fixture = LoadFixture();
        Assert.Equal(LanSync.Version, fixture.GetProperty("version").GetInt32());
        Assert.Equal(LanSync.ServiceType, fixture.GetProperty("serviceType").GetString());
        Assert.Equal(LanSync.PreferredPort, fixture.GetProperty("preferredPort").GetInt32());

        var paths = fixture.GetProperty("paths");
        Assert.Equal(LanSync.PairPath, paths.GetProperty("pair").GetString());
        Assert.Equal(LanSync.ExchangePath, paths.GetProperty("exchange").GetString());
        Assert.Equal(LanSync.EventsPath, paths.GetProperty("events").GetString());
    }

    [Fact]
    public void NormalizesFormatsAndRejectsPairingCodesFromFixture()
    {
        var pairingCode = LoadFixture().GetProperty("pairingCode");
        Assert.Equal(LanSync.PairingCodeAlphabet, pairingCode.GetProperty("alphabet").GetString());
        Assert.Equal(LanSync.PairingCodeLength, pairingCode.GetProperty("length").GetInt32());

        foreach (var item in pairingCode.GetProperty("normalize").EnumerateArray())
        {
            Assert.Equal(item.GetProperty("output").GetString(), LanSync.NormalizeCode(item.GetProperty("input").GetString()));
        }
        foreach (var item in pairingCode.GetProperty("format").EnumerateArray())
        {
            Assert.Equal(item.GetProperty("output").GetString(), LanSync.FormatCode(item.GetProperty("input").GetString()));
        }
        foreach (var invalid in pairingCode.GetProperty("invalid").EnumerateArray())
        {
            Assert.Null(LanSync.NormalizeCode(invalid.GetString()));
            Assert.Null(LanSync.FormatCode(invalid.GetString()));
        }
    }

    [Fact]
    public void ComputesCertificatePinFromFixture()
    {
        var pin = LoadFixture().GetProperty("pin");
        foreach (var item in pin.GetProperty("cases").EnumerateArray())
        {
            byte[] der = Convert.FromBase64String(item.GetProperty("spkiDerBase64").GetString()!);
            string computed = LanSync.ComputePin(der);
            Assert.Equal(item.GetProperty("pin").GetString(), computed);
            Assert.True(LanSync.IsValidPin(computed));
        }
    }

    [Fact]
    public void ParsesValidAndRejectsInvalidQrPayloadsFromFixture()
    {
        var qr = LoadFixture().GetProperty("qrPayload");
        foreach (var item in qr.GetProperty("valid").EnumerateArray())
        {
            var parsed = LanSync.ParseQrPayload(item.GetProperty("text").GetString());
            Assert.NotNull(parsed);
            var expected = item.GetProperty("parsed");
            Assert.Equal(expected.GetProperty("v").GetInt32(), parsed.V);
            Assert.Equal(expected.GetProperty("id").GetString(), parsed.Id);
            Assert.Equal(expected.GetProperty("name").GetString(), parsed.Name);
            Assert.Equal(expected.GetProperty("ips").EnumerateArray().Select(e => e.GetString()!).ToArray(), parsed.Ips);
            Assert.Equal(expected.GetProperty("port").GetInt32(), parsed.Port);
            Assert.Equal(expected.GetProperty("pin").GetString(), parsed.Pin);
            Assert.Equal(expected.GetProperty("code").GetString(), parsed.Code);
        }
        foreach (var item in qr.GetProperty("invalid").EnumerateArray())
        {
            Assert.Null(LanSync.ParseQrPayload(item.GetProperty("text").GetString()));
        }
    }

    [Fact]
    public void ParsesAndRejectsManualAddressesFromFixture()
    {
        var manual = LoadFixture().GetProperty("manualAddress");
        foreach (var item in manual.GetProperty("valid").EnumerateArray())
        {
            var parsed = LanSync.ParseManualAddress(item.GetProperty("input").GetString());
            Assert.NotNull(parsed);
            Assert.Equal(item.GetProperty("host").GetString(), parsed.Host);
            Assert.Equal(item.GetProperty("port").GetInt32(), parsed.Port);
        }
        foreach (var item in manual.GetProperty("invalid").EnumerateArray())
        {
            Assert.Null(LanSync.ParseManualAddress(item.GetString()));
        }
    }

    [Fact]
    public void BuildsPortableEntriesAndKeysFromFixture()
    {
        var portable = LoadFixture().GetProperty("portableEntry");
        foreach (var item in portable.GetProperty("cases").EnumerateArray())
        {
            var track = item.GetProperty("track");
            string hash = track.GetProperty("hash").GetString()!;
            string title = track.GetProperty("title").GetString()!;
            string artist = track.GetProperty("artist").GetString()!;
            string? album = track.GetProperty("album").ValueKind == JsonValueKind.Null ? null : track.GetProperty("album").GetString();
            long? durationMs = track.GetProperty("durationMs").ValueKind == JsonValueKind.Null ? null : track.GetProperty("durationMs").GetInt64();

            var entry = LanSync.ToPortableEntry(hash, title, artist, album, durationMs);
            var expected = item.GetProperty("portable");
            Assert.Equal(expected.GetProperty("source").GetString(), entry.Source);
            Assert.Equal(expected.GetProperty("hash").GetString(), entry.Hash);
            Assert.Equal(expected.GetProperty("title").GetString(), entry.Title);
            Assert.Equal(expected.GetProperty("artist").GetString(), entry.Artist);
            Assert.Equal(expected.GetProperty("album").ValueKind == JsonValueKind.Null ? null : expected.GetProperty("album").GetString(), entry.Album);
            Assert.Equal(expected.GetProperty("durationMs").ValueKind == JsonValueKind.Null ? null : expected.GetProperty("durationMs").GetInt64(), entry.DurationMs);
            Assert.Equal(item.GetProperty("key").GetString(), LanSync.PortableKey(hash));

            var json = JsonSerializer.SerializeToElement(entry, Contracts.Json);
            Assert.Equal(6, json.EnumerateObject().Count());
            Assert.False(json.TryGetProperty("id", out _));
            Assert.False(json.TryGetProperty("path", out _));
            Assert.False(json.TryGetProperty("uri", out _));
        }
    }

    [Fact]
    public void MergesPreferencesByLastWriteWinsFromFixture()
    {
        var prefs = LoadFixture().GetProperty("preferences");
        foreach (var item in prefs.GetProperty("cases").EnumerateArray())
        {
            var stored = item.GetProperty("stored").Deserialize<SyncPreferences>(Contracts.Json)!;
            var incoming = item.GetProperty("incoming").Deserialize<SyncPreferences>(Contracts.Json)!;
            var expected = item.GetProperty("result").Deserialize<SyncPreferences>(Contracts.Json)!;
            Assert.Equal(expected, LanSync.MergePreferences(stored, incoming));
        }
    }
}
