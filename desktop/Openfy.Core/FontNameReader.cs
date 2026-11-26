using System.Buffers.Binary;
using System.Text;

namespace Openfy.Core;

public sealed record SfntFontInfo(string Format, string Family, string LegacyFamily, string? Subfamily = null, int? Weight = null);

/// <summary>
/// Native twin of shared/utils/font-name.ts: parses the sfnt directory, `name`, and `OS/2` tables
/// of TTF and OTF files. Rejects .ttc/.otc font collections and malformed files.
/// </summary>
public static class FontNameReader
{
    private const uint SfntTtf1 = 0x00010000;
    private const uint SfntTtfTrue = 0x74727565; // 'true'
    private const uint SfntOtf = 0x4F54544F; // 'OTTO'
    private const uint SfntTtc = 0x74746366; // 'ttcf'

    public static SfntFontInfo ParseFile(string path) => Parse(File.ReadAllBytes(path));

    public static SfntFontInfo Parse(ReadOnlySpan<byte> data)
    {
        if (data.Length < 12) throw new InvalidDataException("Font file is too small.");
        uint sfntVersion = BinaryPrimitives.ReadUInt32BigEndian(data);
        if (sfntVersion == SfntTtc) throw new InvalidDataException("Font collections (.ttc/.otc) are not supported.");
        string format = sfntVersion switch
        {
            SfntTtf1 or SfntTtfTrue => "ttf",
            SfntOtf => "otf",
            _ => throw new InvalidDataException("Unsupported font header."),
        };

        ushort numTables = BinaryPrimitives.ReadUInt16BigEndian(data.Slice(4, 2));
        if (numTables == 0 || 12 + numTables * 16 > data.Length)
            throw new InvalidDataException("Invalid sfnt table directory.");

        int nameOffset = 0, nameLength = 0;
        int os2Offset = 0, os2Length = 0;
        for (int i = 0; i < numTables; i++)
        {
            var entry = data.Slice(12 + i * 16, 16);
            uint offset = BinaryPrimitives.ReadUInt32BigEndian(entry.Slice(8, 4));
            uint length = BinaryPrimitives.ReadUInt32BigEndian(entry.Slice(12, 4));
            if (offset > (uint)data.Length || length > (uint)(data.Length - (int)offset))
                throw new InvalidDataException("Invalid sfnt table bounds.");
            if (entry[0] == (byte)'n' && entry[1] == (byte)'a' && entry[2] == (byte)'m' && entry[3] == (byte)'e')
            {
                nameOffset = (int)offset;
                nameLength = (int)length;
            }
            else if (entry[0] == (byte)'O' && entry[1] == (byte)'S' && entry[2] == (byte)'/' && entry[3] == (byte)'2')
            {
                os2Offset = (int)offset;
                os2Length = (int)length;
            }
        }
        if (nameOffset == 0 || nameLength < 6) throw new InvalidDataException("Missing sfnt name table.");

        var nameTable = data.Slice(nameOffset, nameLength);
        ushort count = BinaryPrimitives.ReadUInt16BigEndian(nameTable.Slice(2, 2));
        ushort stringOffset = BinaryPrimitives.ReadUInt16BigEndian(nameTable.Slice(4, 2));
        if (6 + count * 12 > nameLength || stringOffset > nameLength)
            throw new InvalidDataException("Invalid sfnt name records.");

        var best = new Dictionary<ushort, (int Score, string Value)>();
        for (int i = 0; i < count; i++)
        {
            var rec = nameTable.Slice(6 + i * 12, 12);
            ushort platformId = BinaryPrimitives.ReadUInt16BigEndian(rec);
            ushort encodingId = BinaryPrimitives.ReadUInt16BigEndian(rec.Slice(2, 2));
            ushort languageId = BinaryPrimitives.ReadUInt16BigEndian(rec.Slice(4, 2));
            ushort nameId = BinaryPrimitives.ReadUInt16BigEndian(rec.Slice(6, 2));
            if (nameId is not (1 or 2 or 16 or 17)) continue;
            ushort len = BinaryPrimitives.ReadUInt16BigEndian(rec.Slice(8, 2));
            ushort off = BinaryPrimitives.ReadUInt16BigEndian(rec.Slice(10, 2));
            if (len == 0 || stringOffset + off + len > nameLength) continue;

            var raw = nameTable.Slice(stringOffset + off, len);
            string value;
            int score;
            if (platformId == 3 && encodingId is 1 or 10)
            {
                value = Encoding.BigEndianUnicode.GetString(raw).Trim();
                score = languageId == 0x0409 ? 100 : 80;
            }
            else if (platformId == 0)
            {
                value = Encoding.BigEndianUnicode.GetString(raw).Trim();
                score = 60;
            }
            else if (platformId == 1 && encodingId == 0)
            {
                value = Encoding.Latin1.GetString(raw).Trim();
                score = languageId == 0 ? 40 : 20;
            }
            else continue;

            if (string.IsNullOrWhiteSpace(value)) continue;
            if (!best.TryGetValue(nameId, out var prev) || score > prev.Score)
                best[nameId] = (score, value);
        }

        string? legacyFamily = best.TryGetValue(1, out var legacy) ? legacy.Value : best.TryGetValue(16, out var typoFallback) ? typoFallback.Value : null;
        string? family = best.TryGetValue(16, out var typo) ? typo.Value : best.TryGetValue(1, out var legacyFallback) ? legacyFallback.Value : null;
        if (string.IsNullOrWhiteSpace(family) || string.IsNullOrWhiteSpace(legacyFamily))
            throw new InvalidDataException("Font does not declare a family name.");
        string? subfamily = best.TryGetValue(2, out var sub) ? sub.Value : best.TryGetValue(17, out var sub2) ? sub2.Value : null;
        int? weight = os2Offset != 0 && os2Length >= 6 ? BinaryPrimitives.ReadUInt16BigEndian(data.Slice(os2Offset + 4, 2)) : null;
        return new SfntFontInfo(format, family, legacyFamily, subfamily, weight);
    }
}
