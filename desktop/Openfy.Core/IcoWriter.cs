using System.Buffers.Binary;

namespace Openfy.Core;

/// <summary>
/// Builds a multi-resolution Windows .ico container wrapping PNG images, matching scripts/create-icons.mjs.
/// </summary>
public static class IcoWriter
{
    public static readonly int[] StandardSizes = [16, 20, 24, 30, 32, 36, 40, 48, 60, 64, 72, 80, 96, 128, 256];

    public static byte[] Build(IReadOnlyList<(int Size, byte[] Png)> frames)
    {
        if (frames.Count == 0) throw new ArgumentException("At least one icon frame is required.", nameof(frames));
        int dirSize = 6 + frames.Count * 16;
        int totalSize = dirSize + frames.Sum(f => f.Png.Length);
        var output = new byte[totalSize];
        BinaryPrimitives.WriteUInt16LittleEndian(output.AsSpan(2, 2), 1); // ICO type
        BinaryPrimitives.WriteUInt16LittleEndian(output.AsSpan(4, 2), (ushort)frames.Count);

        int offset = dirSize;
        for (int i = 0; i < frames.Count; i++)
        {
            var (size, png) = frames[i];
            int entry = 6 + i * 16;
            byte dim = size >= 256 ? (byte)0 : (byte)size;
            output[entry] = dim;
            output[entry + 1] = dim;
            BinaryPrimitives.WriteUInt16LittleEndian(output.AsSpan(entry + 4, 2), 1);  // planes
            BinaryPrimitives.WriteUInt16LittleEndian(output.AsSpan(entry + 6, 2), 32); // bpp
            BinaryPrimitives.WriteUInt32LittleEndian(output.AsSpan(entry + 8, 4), (uint)png.Length);
            BinaryPrimitives.WriteUInt32LittleEndian(output.AsSpan(entry + 12, 4), (uint)offset);
            png.CopyTo(output, offset);
            offset += png.Length;
        }
        return output;
    }
}
